import CrucibleCore
import CrucibleDesign
import UIKit

final class TVSceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    private var coordinator: TVAppCoordinator?
    private var eyeComfortHold: TVEyeComfortHold?

    func scene(
        _ scene: UIScene,
        willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let windowScene = scene as? UIWindowScene else { return }
        let window = UIWindow(windowScene: windowScene)
        window.tintColor = Theme.Color.accent
        window.backgroundColor = Theme.Color.canvas
        TVAppearanceController.apply(to: window)
        self.window = window
        window.makeKeyAndVisible()
        EyeComfortLightView.install(in: window)
        eyeComfortHold = TVEyeComfortHold(window: window)

        let coordinator = TVAppCoordinator(window: window)
        self.coordinator = coordinator
        coordinator.start(openingURLs: connectionOptions.urlContexts.map(\.url))
    }

    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        coordinator?.open(urls: URLContexts.map(\.url))
    }

    func sceneWillEnterForeground(_ scene: UIScene) {
        coordinator?.sceneWillEnterForeground()
        Task { await GuideStore.shared.refresh() }
    }

    func sceneDidEnterBackground(_ scene: UIScene) {
        coordinator?.sceneDidEnterBackground()
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        coordinator?.stop()
        coordinator = nil
    }
}
