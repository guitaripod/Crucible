//! Work a device asked for and waits on: a recap or an answer runs in the background, and the device long-polls for
//! it. A job belongs to the person who asked; anyone else is told it does not exist.

use std::collections::HashMap;
use std::future::Future;
use std::sync::{Arc, Mutex, PoisonError};
use std::time::{Duration, Instant};

use serde_json::Value;
use tokio::sync::watch;

/// How long a finished job's result is kept for the device to collect.
const KEPT_FOR: Duration = Duration::from_secs(30 * 60);
/// Jobs one person may have running at once.
pub const PER_PERSON: usize = 2;

/// Where a job is.
#[derive(Clone, Debug, PartialEq)]
pub enum State {
    Working(Progress),
    Done(Value),
    Failed(String),
}

/// How far a job has come, in the job's own words, numbered so a device can wait for the next change.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Progress {
    pub revision: u64,
    pub value: Value,
}

impl State {
    fn is_working(&self) -> bool {
        matches!(self, State::Working(_))
    }
}

/// Where a running job says how far it has come.
#[derive(Clone)]
pub struct Reporter(Arc<watch::Sender<State>>);

impl Reporter {
    pub fn report(&self, value: Value) {
        self.0.send_if_modified(|state| match state {
            State::Working(progress) if progress.value != value => {
                *progress = Progress { revision: progress.revision + 1, value };
                true
            }
            _ => false,
        });
    }
}

struct Job {
    person: String,
    /// What the job makes, for one that a second request joins instead of starting it again.
    about: Option<String>,
    created: Instant,
    state: watch::Receiver<State>,
}

#[derive(Default)]
pub struct Jobs {
    jobs: Mutex<HashMap<String, Job>>,
}

impl Jobs {
    fn lock(&self) -> std::sync::MutexGuard<'_, HashMap<String, Job>> {
        self.jobs.lock().unwrap_or_else(PoisonError::into_inner)
    }

    /// Whether `person` may start another job now.
    pub fn has_room(&self, person: &str) -> bool {
        let jobs = self.lock();
        jobs.values().filter(|job| job.person == person && job.state.borrow().is_working()).count() < PER_PERSON
    }

    /// Runs `work` in the background and returns the job's id.
    pub fn start<F>(&self, person: &str, work: F) -> String
    where
        F: Future<Output = Result<Value, String>> + Send + 'static,
    {
        self.start_reporting(person, None, |_| work)
    }

    /// The job making `about` for `person` right now.
    pub fn running(&self, person: &str, about: &str) -> Option<String> {
        let jobs = self.lock();
        let found = jobs.iter().find(|(_, job)| job.person == person && job.about.as_deref() == Some(about) && job.state.borrow().is_working());
        found.map(|(id, _)| id.clone())
    }

    /// Runs `work`, which says how far it has come through the reporter it is given, and returns the job's id. `about`
    /// names what it makes, for `running` to find.
    pub fn start_reporting<W, F>(&self, person: &str, about: Option<String>, work: W) -> String
    where
        W: FnOnce(Reporter) -> F,
        F: Future<Output = Result<Value, String>> + Send + 'static,
    {
        let id = uuid::Uuid::new_v4().to_string();
        let (sender, receiver) = watch::channel(State::Working(Progress::default()));
        let sender = Arc::new(sender);
        let work = work(Reporter(sender.clone()));
        {
            let mut jobs = self.lock();
            jobs.retain(|_, job| job.created.elapsed() < KEPT_FOR);
            jobs.insert(id.clone(), Job { person: person.into(), about, created: Instant::now(), state: receiver });
        }
        tokio::spawn(async move {
            let state = match work.await {
                Ok(value) => State::Done(value),
                Err(message) => State::Failed(message),
            };
            let _ = sender.send(state);
        });
        id
    }

    /// The job's state, waiting up to `wait` for it to finish or, with `after`, for progress newer than
    /// that revision; `None` when there is no such job for this person.
    pub async fn wait(&self, id: &str, person: &str, wait: Duration, after: Option<u64>) -> Option<State> {
        let mut receiver = {
            let jobs = self.lock();
            let job = jobs.get(id).filter(|job| job.person == person)?;
            job.state.clone()
        };
        let news = |state: &State| match state {
            State::Working(progress) => after.is_some_and(|after| progress.revision > after),
            _ => true,
        };
        let _ = tokio::time::timeout(wait, receiver.wait_for(news)).await;
        let state = receiver.borrow().clone();
        Some(state)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    #[tokio::test]
    async fn a_job_belongs_to_whoever_started_it() {
        let jobs = Jobs::default();
        let id = jobs.start("marcus", async { Ok(json!({"text": "hi"})) });
        assert_eq!(jobs.wait(&id, "marcus", Duration::from_secs(5), None).await, Some(State::Done(json!({"text": "hi"}))));
        assert_eq!(jobs.wait(&id, "dana", Duration::from_secs(1), None).await, None);
    }

    #[tokio::test]
    async fn waiting_returns_working_when_time_runs_out() {
        let jobs = Jobs::default();
        let id = jobs.start("marcus", async {
            tokio::time::sleep(Duration::from_secs(5)).await;
            Ok(Value::Null)
        });
        assert_eq!(jobs.wait(&id, "marcus", Duration::from_millis(50), None).await, Some(State::Working(Progress::default())));
        assert!(jobs.has_room("marcus"));
        let _second = jobs.start("marcus", async {
            tokio::time::sleep(Duration::from_secs(5)).await;
            Ok(Value::Null)
        });
        assert!(!jobs.has_room("marcus"));
    }

    #[tokio::test]
    async fn waiting_after_a_revision_returns_with_the_next_progress() {
        let jobs = Jobs::default();
        let (go, gone) = tokio::sync::oneshot::channel::<()>();
        let id = jobs.start_reporting("marcus", Some("subtitles:7".into()), |reporter| async move {
            reporter.report(json!({"stage": "reading"}));
            reporter.report(json!({"stage": "reading"}));
            let _ = gone.await;
            reporter.report(json!({"stage": "adding"}));
            tokio::time::sleep(Duration::from_secs(5)).await;
            Ok(Value::Null)
        });
        let long = Duration::from_secs(5);
        assert_eq!(jobs.wait(&id, "marcus", long, Some(0)).await, Some(State::Working(Progress { revision: 1, value: json!({"stage": "reading"}) })));
        go.send(()).expect("the job waits");
        assert_eq!(jobs.wait(&id, "marcus", long, Some(1)).await, Some(State::Working(Progress { revision: 2, value: json!({"stage": "adding"}) })));
    }

    #[tokio::test]
    async fn a_running_job_is_joined_only_by_its_person_and_only_until_it_ends() {
        let jobs = Jobs::default();
        let (go, gone) = tokio::sync::oneshot::channel::<()>();
        let id = jobs.start_reporting("marcus", Some("subtitles:7".into()), |_| async move {
            let _ = gone.await;
            Ok(Value::Null)
        });
        assert_eq!(jobs.running("marcus", "subtitles:7"), Some(id.clone()));
        assert_eq!(jobs.running("marcus", "subtitles:8"), None);
        assert_eq!(jobs.running("dana", "subtitles:7"), None);
        go.send(()).expect("the job waits");
        assert_eq!(jobs.wait(&id, "marcus", Duration::from_secs(5), None).await, Some(State::Done(Value::Null)));
        assert_eq!(jobs.running("marcus", "subtitles:7"), None);
    }
}
