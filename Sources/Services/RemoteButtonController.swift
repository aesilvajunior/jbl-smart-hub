import Foundation
import MediaPlayer

/// Captura os cliques do botão físico Play/Pause da JBL Go 2 (via AVRCP/MPRemoteCommandCenter)
/// para acionar ou interromper a assistente inteligente sem precisar tocar no iPhone.
@MainActor
final class RemoteButtonController: ObservableObject {
    var onTriggerAssistant: (() -> Void)?
    var onStopAssistant: (() -> Void)?

    private var isConfigured = false

    func activate(statusText: String = "Pronto • Pressione Play na JBL") {
        let center = MPRemoteCommandCenter.shared()

        if !isConfigured {
            center.togglePlayPauseCommand.isEnabled = true
            center.togglePlayPauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in
                    self?.onTriggerAssistant?()
                }
                return .success
            }

            center.playCommand.isEnabled = true
            center.playCommand.addTarget { [weak self] _ in
                Task { @MainActor in
                    self?.onTriggerAssistant?()
                }
                return .success
            }

            center.pauseCommand.isEnabled = true
            center.pauseCommand.addTarget { [weak self] _ in
                Task { @MainActor in
                    self?.onStopAssistant?()
                }
                return .success
            }

            center.nextTrackCommand.isEnabled = true
            center.nextTrackCommand.addTarget { [weak self] _ in
                Task { @MainActor in
                    self?.onTriggerAssistant?()
                }
                return .success
            }

            isConfigured = true
        }

        updateNowPlaying(statusText: statusText)
    }

    func updateNowPlaying(statusText: String) {
        var info: [String: Any] = [:]
        info[MPMediaItemPropertyTitle] = "JBL Smart Hub"
        info[MPMediaItemPropertyArtist] = statusText
        info[MPNowPlayingInfoPropertyPlaybackRate] = 1.0
        info[MPNowPlayingInfoPropertyIsLiveStream] = true
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
