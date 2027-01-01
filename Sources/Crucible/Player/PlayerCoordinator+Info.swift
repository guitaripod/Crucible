import CrucibleCore

extension PlayerCoordinator {
    /// Reads the server's full record of the title for the info panel and the deck's line under the title. The stream
    /// resolver has usually just read the same record, so this rarely costs a request of its own; a failure leaves the
    /// panel with what the stream itself says.
    func loadTitleDetail() {
        guard !request.isExtra, titleDetail == nil else { return }
        let ratingKey = request.ratingKey
        let api = self.api
        titleDetailTask?.cancel()
        titleDetailTask = Task { [weak self] in
            let record = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
            guard !Task.isCancelled, let self, let record else { return }
            self.titleDetail = record
            if self.deck != nil { self.refreshDeck() }
        }
    }
}
