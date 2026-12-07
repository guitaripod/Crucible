import Foundation

/// The sound one show or movie keeps for itself over Settings: its dialogue processing, whether its volume may pass 100%,
/// and the sync of its sound and subtitles. A value left nil follows Settings, and the sync, which Settings has none of, is
/// then none at all. A show's episodes share one; a movie is its own.
package struct TitleSound: Codable, Equatable, Sendable {
    /// Dialogue processing: none, speech lifted against everything else, or loud passages brought down for late nights.
    package enum Dialogue: String, Codable, CaseIterable, Sendable {
        case off, clearSpeech, night
    }

    package var dialogue: Dialogue?
    package var volumeBoost: Bool?
    /// Seconds the sound is moved to meet the picture, positive for later.
    package var audioDelay: Double?
    /// Seconds the subtitles are moved to meet the picture, positive for later.
    package var subtitleDelay: Double?

    package init(dialogue: Dialogue? = nil, volumeBoost: Bool? = nil, audioDelay: Double? = nil, subtitleDelay: Double? = nil) {
        self.dialogue = dialogue
        self.volumeBoost = volumeBoost
        self.audioDelay = audioDelay
        self.subtitleDelay = subtitleDelay
    }

    /// Whether it asks for nothing beyond Settings, which is when there is nothing to keep.
    package var isDefault: Bool {
        dialogue == nil && volumeBoost == nil && (audioDelay ?? 0) == 0 && (subtitleDelay ?? 0) == 0
    }
}
