import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The words of the person's own model on Linux, where Crucible's AI is theirs (D1).
enum OwnModelCopy {
    static let title = String(localized: "Your Own Model", comment: "Linux settings for the OpenAI-compatible model What to Watch and recaps run on")
    static let explanation = String(localized: "What to Watch and recaps run on a model you choose: any OpenAI-compatible address, such as llama.cpp, Ollama, LM Studio or vLLM on your network, or a hosted service with its key. It gets your request and the titles, years, genres, lengths, ratings and watched state of your films and series. Nothing else leaves this computer.", comment: "Explanation in the Linux settings for the person's own model")
    static let address = String(localized: "Address", comment: "Setting: the web address of the person's own model, e.g. http://192.168.1.20:8080/v1")
    static let model = String(localized: "Model", comment: "Setting: the name of the model to ask at the person's own address")
    static let key = String(localized: "API Key", comment: "Setting: the key the person's own model server asks for")
    static let notSet = String(localized: "Not Set", comment: "Value of a setting nobody has filled in")
    static let saved = String(localized: "Saved", comment: "Value of the API key setting once a key is stored")
    static let check = String(localized: "Check the Model", comment: "Row that asks the person's own model a test question")
    static let checking = String(localized: "Checking…", comment: "While Crucible asks the person's own model a test question")
    static let answered = String(localized: "Your model answered.", comment: "Alert after a successful test of the person's own model")
    static let remove = String(localized: "Remove Model", comment: "Row that forgets the address, model and key of the person's own model")
    static let badAddress = String(localized: "Couldn’t Use That Address", comment: "Alert when the typed model address is not a web address")
    static let addressHint = String(localized: "Type an address such as http://192.168.1.20:8080/v1.", comment: "How to type the address of the person's own model")
    static let addressPlaceholder = "http://192.168.1.20:8080/v1"
    static let modelPlaceholder = String(localized: "The model's name, e.g. qwen3", comment: "Placeholder of the model name field")
    static let keyPlaceholder = String(localized: "Leave empty when the server needs none", comment: "Placeholder of the API key field")
    static let warmedUpModel = String(localized: "Warmed Up Model", comment: "Own model: the automatic choice, whichever model the server has loaded")
    static let warmedUpModelDetail = String(localized: "Always uses whichever model your server has loaded right now.", comment: "Own model: what choosing the warmed up model does")
    static let warmedUp = String(localized: "Warmed Up", comment: "Own model: the model is loaded on the server now")
    static let pickerDetail = String(localized: "Choose a model your server lists, or let Crucible use whichever one is warmed up right now.", comment: "Own model picker: what the screen chooses between")
    static let typeModel = String(localized: "Type Model…", comment: "Own model picker: row that opens a field for a model name")
    static let couldNotList = String(localized: "Couldn’t List Models", comment: "Own model picker: the server's model list could not be read")
    static let listingFailed = String(localized: "Check that the model server is running, then try again.", comment: "Own model picker: why the model list could not be read")
    static let addressFirstTitle = String(localized: "Set Up the Address First", comment: "Own model settings: tapping Model before an address is set")
    static let addressFirstDetail = String(localized: "Type your model server's address, then choose a model.", comment: "Own model settings: what to do before choosing a model")
    static let askExplanation = String(localized: "Say what you feel like and Crucible picks from your own library. Your words and the titles, years, genres, lengths, ratings and watched state of your films and series go to your model to choose. Nothing else leaves this computer.", comment: "What to Watch on Linux: what is sent to the person's own model")

    /// Why the person's model gave no answer, in place of the hosted model's reasons.
    static func refusal(_ error: HostedBrainError) -> String {
        switch error {
        case .offline:
            return String(localized: "Couldn't choose because your model isn't answering. Check that it is running and its address is right, then try again.", comment: "What to Watch on Linux when the person's model cannot be reached")
        case .busy:
            return String(localized: "Couldn't choose because your model is busy. Try again in a minute.", comment: "What to Watch on Linux when the person's model is busy")
        case .unavailable:
            return String(localized: "Set up your own model in Settings to use What to Watch.", comment: "What to Watch on Linux before a model is set up")
        case .failed, .needsPro, .allowanceUsed, .unavailableInRegion:
            return String(localized: "Couldn't choose because your model gave no usable answer. Check its name in Settings, then try again.", comment: "What to Watch on Linux when the person's model answered with an error or nonsense")
        case .declined:
            return WatchCopy.failure(.brain(.declined))
        }
    }

    static func failure(_ failure: WatchFailure) -> String {
        if case .brain(let error) = failure { return refusal(error) }
        return WatchCopy.failure(failure)
    }

    static let recapSends = String(localized: "Writing a recap sends the name of the series and these descriptions to your model. Nothing else leaves this computer.", comment: "Linux: what a described Previously On sends to the person's own model")
    static let recapSetup = String(localized: "Set up your own model in Settings to have these written into one recap.", comment: "Linux: hint under a Previously On made from descriptions when no model is set up")

    /// Why the person's model wrote no recap, in place of the hosted model's reasons.
    static func recapFailure(_ error: HostedBrainError) -> String {
        switch error {
        case .offline:
            return String(localized: "Couldn't write the recap because your model isn't answering. Check that it is running and its address is right, then try again.", comment: "Linux Previously On when the person's model cannot be reached")
        case .busy:
            return String(localized: "Couldn't write the recap because your model is busy. Try again in a minute.", comment: "Linux Previously On when the person's model is busy")
        case .unavailable:
            return recapSetup
        case .failed, .declined, .needsPro, .allowanceUsed, .unavailableInRegion:
            return String(localized: "Couldn't write the recap because your model gave no usable answer. Check its name in Settings, then try again.", comment: "Linux Previously On when the person's model answered with an error or nonsense")
        }
    }
}

/// Settings › Your Own Model (Linux only, D1): the address, the model and the key What to Watch and recaps run on, a check
/// that asks the model a small question, and Remove.
@MainActor
final class OwnModelSettingsScreen: SettingsScaffold {
    private enum RowID {
        static let address = "ownModel.address"
        static let model = "ownModel.model"
        static let key = "ownModel.key"
        static let check = "ownModel.check"
        static let remove = "ownModel.remove"
    }

    private let panel = ContextPanel(content: .init(symbol: "sparkles", title: OwnModelCopy.title, body: OwnModelCopy.explanation))
    private var isChecking = false
    /// Whether a key is saved, read from the keyring off the main thread (a locked or slow keyring must not hold up the
    /// screen); nil until the first read answers.
    private var keySaved: Bool?
    /// The warmed-up model's shown name while no model is named, read from the server so the row says which one runs.
    private var warmedName: String?
    private var warmedTask: Task<Void, Never>?

    init() {
        super.init(title: OwnModelCopy.title)
        installContext(panel)
        render()
    }

    override func screenDidAppear() {
        render()
        refreshWarmed()
        Task { [weak self] in
            let saved = await Task.detached { OwnModel.hasKey }.value
            guard let self, self.keySaved != saved else { return }
            self.keySaved = saved
            self.render()
        }
    }

    override func screenWillDisappear() {
        warmedTask?.cancel()
        warmedTask = nil
    }

    private func render() {
        let modelValue: String
        if let model = OwnModel.model {
            modelValue = model
        } else if let warmedName {
            modelValue = String(localized: "Warmed Up · \(warmedName)", comment: "Own model: the model chosen automatically, e.g. Warmed Up · Pennyroyal")
        } else {
            modelValue = OwnModelCopy.warmedUp
        }
        var items = [
            RowItem(id: RowID.address, title: OwnModelCopy.address, value: OwnModel.address.map(Self.shortAddress) ?? OwnModelCopy.notSet, symbol: "link", accessory: .chevron),
            RowItem(id: RowID.model, title: OwnModelCopy.model, value: modelValue, symbol: "sparkles", accessory: .chevron),
            RowItem(id: RowID.key, title: OwnModelCopy.key, value: keySaved.map { $0 ? OwnModelCopy.saved : OwnModelCopy.notSet } ?? "",
                    symbol: "key", accessory: .chevron),
        ]
        if OwnModel.isConfigured {
            items.append(RowItem(id: RowID.check, title: isChecking ? OwnModelCopy.checking : OwnModelCopy.check, symbol: "checkmark.circle", isEnabled: !isChecking))
            items.append(RowItem(id: RowID.remove, title: OwnModelCopy.remove, symbol: "trash", isDestructive: true))
        }
        setRows(items)
    }

    /// Reads which model the server has warmed up, to name it in the Model row while no model is chosen by hand.
    private func refreshWarmed() {
        warmedTask?.cancel()
        guard OwnModel.address != nil, OwnModel.usesWarmedModel else {
            warmedTask = nil
            guard warmedName != nil else { return }
            warmedName = nil
            render()
            return
        }
        warmedTask = Task { [weak self] in
            let models = try? await OwnModel.listedModels()
            guard !Task.isCancelled, let self else { return }
            let name = models.flatMap { OpenAICompatibleBrain.warmed(in: $0) }?.displayName
            guard self.warmedName != name else { return }
            self.warmedName = name
            self.render()
        }
    }

    /// "192.168.1.20:8080/v1" for the row: the address without its scheme.
    private static func shortAddress(_ url: URL) -> String {
        let text = url.absoluteString
        guard let range = text.range(of: "://") else { return text }
        return String(text[range.upperBound...])
    }

    override func rowSelected(_ id: String) {
        guard let window else { return }
        switch id {
        case RowID.address:
            ask(OwnModelCopy.address, placeholder: OwnModelCopy.addressPlaceholder, text: OwnModel.address?.absoluteString ?? "") { [weak self] typed in
                guard OwnModel.setAddress(typed) else {
                    AlertView.notice(title: OwnModelCopy.badAddress, message: OwnModelCopy.addressHint, in: window)
                    return
                }
                self?.render()
                self?.refreshWarmed()
            }
        case RowID.model:
            guard OwnModel.address != nil else {
                AlertView.notice(title: OwnModelCopy.addressFirstTitle, message: OwnModelCopy.addressFirstDetail, in: window)
                return
            }
            navigation?.push(OwnModelPickerScreen())
        case RowID.key:
            ask(OwnModelCopy.key, placeholder: OwnModelCopy.keyPlaceholder, text: "", secure: true) { [weak self] typed in
                OwnModel.setKey(typed)
                self?.keySaved = !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                self?.render()
            }
        case RowID.check:
            check()
        case RowID.remove:
            AlertView.confirm(title: OwnModelCopy.remove, message: nil, confirm: OwnModelCopy.remove, in: window) { [weak self] in
                OwnModel.remove()
                self?.keySaved = false
                self?.render()
            }
        default:
            break
        }
    }

    private func ask(_ title: String, placeholder: String, text: String, secure: Bool = false, then save: @escaping (String) -> Void) {
        guard let window else { return }
        weak var alert: AlertView?
        let shown = AlertView(title: title, actions: [
            AlertView.Action(String(localized: "Save")) { save(alert?.text ?? "") },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ], fieldPlaceholder: placeholder, fieldText: text, secureField: secure)
        alert = shown
        shown.present(in: window)
    }

    /// Asks the model to turn a small request into limits, which shows the address, the model and the key all work.
    private func check() {
        guard let brain = OwnModel.brain, !isChecking else { return }
        isChecking = true
        render()
        let input = "Current year: \(Calendar.current.component(.year, from: Date()))\nRequest: something funny under two hours"
        Task { [weak self] in
            let message: String
            let title: String
            do throws(HostedBrainError) {
                let reply = try await brain.ask(alias: WatchPicker.planAlias, input: input, language: HostedBrain.language)
                let parsed = reply.data(using: .utf8).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]
                if parsed?["kind"] != nil {
                    (title, message) = (OwnModelCopy.answered, "")
                } else {
                    (title, message) = (OwnModelCopy.title, OwnModelCopy.refusal(.failed))
                }
            } catch {
                (title, message) = (OwnModelCopy.title, OwnModelCopy.refusal(error))
            }
            guard let self else { return }
            self.isChecking = false
            self.render()
            guard let window = self.window else { return }
            AlertView.notice(title: title, message: message.isEmpty ? nil : message, in: window)
        }
    }
}

/// Settings › Your Own Model › Model: the warmed-up model without naming one, every model the address lists with the
/// loaded ones first, and a field for a server that lists none.
@MainActor
final class OwnModelPickerScreen: SettingsScaffold {
    private enum RowID {
        static let warmed = "ownModel.picker.warmed"
        static let model = "ownModel.picker.model."
        static let typed = "ownModel.picker.typed"
    }

    private var models: [OpenAICompatibleModel] = []
    private var loadTask: Task<Void, Never>?

    init() {
        super.init(title: OwnModelCopy.model, detail: OwnModelCopy.pickerDetail)
        presentState(.loading(title: OwnModelCopy.model))
    }

    override func screenDidAppear() {
        load()
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        loadTask = nil
    }

    private func load() {
        loadTask?.cancel()
        presentState(.loading(title: OwnModelCopy.model))
        loadTask = Task { [weak self] in
            do throws(HostedBrainError) {
                let listed = try await OwnModel.listedModels()
                guard !Task.isCancelled, let self else { return }
                self.models = listed
                self.presentState(nil)
                self.render()
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.presentState(.error(title: OwnModelCopy.couldNotList, message: OwnModelCopy.listingFailed,
                                         retryTitle: String(localized: "Try Again"), retry: { [weak self] in self?.load() }))
            }
        }
    }

    private func render() {
        var items = [
            RowItem(id: RowID.warmed, title: OwnModelCopy.warmedUpModel, subtitle: OwnModelCopy.warmedUpModelDetail,
                    symbol: "flame.fill", accessory: OwnModel.usesWarmedModel ? .checkmark : .none),
        ]
        for model in OpenAICompatibleBrain.offered(models) {
            let detail = [model.name == nil ? nil : model.id, model.detail].compactMap { $0 }.joined(separator: " · ")
            items.append(RowItem(id: RowID.model + model.id, title: model.displayName, subtitle: detail.isEmpty ? nil : detail,
                                 value: model.isLoaded ? OwnModelCopy.warmedUp : nil, symbol: model.isLoaded ? "flame.fill" : "cpu",
                                 accessory: OwnModel.model == model.id ? .checkmark : .none))
        }
        items.append(RowItem(id: RowID.typed, title: OwnModelCopy.typeModel, subtitle: OwnModel.model ?? OwnModelCopy.warmedUpModel,
                             symbol: "square.and.pencil", accessory: .chevron))
        setRows(items)
    }

    override func rowSelected(_ id: String) {
        if id == RowID.warmed {
            OwnModel.setModel("")
            _ = navigation?.pop()
        } else if id == RowID.typed {
            askForModel()
        } else if id.hasPrefix(RowID.model) {
            OwnModel.setModel(String(id.dropFirst(RowID.model.count)))
            _ = navigation?.pop()
        }
    }

    private func askForModel() {
        guard let window else { return }
        weak var alert: AlertView?
        let shown = AlertView(title: OwnModelCopy.model, actions: [
            AlertView.Action(String(localized: "Save")) { [weak self] in
                OwnModel.setModel(alert?.text ?? "")
                _ = self?.navigation?.pop()
            },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ], fieldPlaceholder: OwnModelCopy.modelPlaceholder, fieldText: OwnModel.model ?? "")
        alert = shown
        shown.present(in: window)
    }
}
