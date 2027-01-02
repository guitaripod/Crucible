/**
 * Noor, who watches along on a real Jellyfin server while the store's pictures are taken.
 *
 *   node marketing/shots/noor.mjs ADDRESS "Deep Field" [SECONDS]
 *
 * Starts a group at that second and keeps it until killed. Once somebody has joined, Noor goes and comes back, so that their player says
 * who joined, and then pauses for both of them.
 */
const [address, film, from = '600'] = process.argv.slice(2)
const device = 'noor-pictures'
let token = ''
let place = Number(from)

const identity = () =>
  `MediaBrowser Client="Pictures", Device="Pictures", DeviceId="${device}", Version="1"` + (token ? `, Token="${token}"` : '')

async function say(method, path, body) {
  const answer = await fetch(address + path, {
    method,
    headers: { Authorization: identity(), 'Content-Type': 'application/json' },
    body: body && JSON.stringify(body),
  })
  if (!answer.ok) throw new Error(`${method} ${path} answered ${answer.status}`)
  const text = await answer.text()
  return text ? JSON.parse(text) : null
}

const ticks = (seconds) => Math.round(seconds * 1e7)
const rest = (seconds) => new Promise((done) => setTimeout(done, seconds * 1000))

const account = await say('POST', '/Users/AuthenticateByName', { Username: 'Noor', Pw: 'fixture' })
token = account.AccessToken
const found = await say('GET', `/Items?recursive=true&includeItemTypes=Movie&searchTerm=${encodeURIComponent(film)}`)
const title = found.Items.find((item) => item.Name === film).Id

const line = new WebSocket(`${address.replace('http', 'ws')}/socket?ApiKey=${token}&deviceId=${device}`)
await new Promise((open, fail) => {
  line.onopen = open
  line.onerror = fail
})
setInterval(() => line.send('{"MessageType":"KeepAlive"}'), 15000)
line.send('{"MessageType":"KeepAlive"}')

let entry = ''
let group = ''
let isHosting = false

async function getReady() {
  await rest(0.4)
  await say('POST', '/SyncPlay/Ready', { When: new Date().toISOString(), PositionTicks: ticks(place), IsPlaying: false, PlaylistItemId: entry })
}

/**
 * Leaves the newcomer alone for a moment, so that the player has somebody to announce, comes back, and soon pauses for both: more than once,
 * as a pause that falls while the group still waits for a player is gone when it goes on.
 */
async function hostsTheNewcomer() {
  await rest(8)
  await say('POST', '/SyncPlay/Leave')
  await rest(4)
  await say('POST', '/SyncPlay/Join', { GroupId: group })
  for (let asked = 0; asked < 3; asked += 1) {
    await rest(4)
    await say('POST', '/SyncPlay/Pause')
  }
  console.log('Noor paused')
}

line.onmessage = async ({ data }) => {
  const { MessageType: kind, Data: news } = JSON.parse(data)
  if (kind === 'SyncPlayCommand') {
    place = news.PositionTicks / 1e7
    if (news.Command === 'Seek') await getReady()
  }
  if (kind !== 'SyncPlayGroupUpdate') return
  group = news.GroupId ?? group
  if (news.Type === 'PlayQueue') {
    entry = news.Data.Playlist[news.Data.PlayingItemIndex].PlaylistItemId
    place = news.Data.StartPositionTicks / 1e7
    await getReady()
  }
  if (news.Type === 'UserJoined' && !isHosting) {
    isHosting = true
    console.log(`${news.Data} came`)
    await hostsTheNewcomer()
  }
}

await say('POST', '/SyncPlay/New', { GroupName: film })
await say('POST', '/SyncPlay/SetNewQueue', { PlayingQueue: [title], PlayingItemPosition: 0, StartPositionTicks: ticks(place) })
console.log(`Noor watches ${film}`)
