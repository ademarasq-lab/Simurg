import UIKit

final class SimurgScreenShield {
    private weak var targetWindow: UIWindow?
    private var obsidianCurtain: UIView?
    private var secureField: UITextField?

    func attach(to window: UIWindow) {
        self.targetWindow = window
        enableHardwareCaptureMask(on: window)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleCaptureStateChange),
            name: UIScreen.capturedDidChangeNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(showObsidianCurtain),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
        handleCaptureStateChange()
    }

    private func enableHardwareCaptureMask(on window: UIWindow) {
        let field = UITextField()
        field.isSecureTextEntry = true
        field.isUserInteractionEnabled = false
        window.addSubview(field)
        field.centerYAnchor.constraint(equalTo: window.centerYAnchor).isActive = true
        field.centerXAnchor.constraint(equalTo: window.centerXAnchor).isActive = true

        window.layer.superlayer?.addSublayer(field.layer)
        field.layer.sublayers?.last?.addSublayer(window.layer)
        self.secureField = field
    }

    @objc private func handleCaptureStateChange() {
        let captured = UIScreen.main.isCaptured
        DispatchQueue.main.async {
            captured ? self.showObsidianCurtain() : self.hideObsidianCurtain()
        }
    }

    @objc private func handleBecomeActive() {
        if !UIScreen.main.isCaptured {
            hideObsidianCurtain()
        }
    }

    @objc private func showObsidianCurtain() {
        guard let window = targetWindow, obsidianCurtain == nil else { return }
        let curtain = UIView(frame: window.bounds)
        curtain.backgroundColor = UIColor(red: 0.039, green: 0.039, blue: 0.047, alpha: 1.0)
        curtain.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        let label = UILabel()
        label.text = "S I M U R G"
        label.font = UIFont(name: "Georgia", size: 20) ?? UIFont.systemFont(ofSize: 20, weight: .light)
        label.textColor = UIColor(red: 0.788, green: 0.659, blue: 0.416, alpha: 0.8)
        label.translatesAutoresizingMaskIntoConstraints = false
        curtain.addSubview(label)

        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: curtain.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: curtain.centerYAnchor)
        ])

        window.addSubview(curtain)
        self.obsidianCurtain = curtain
    }

    private func hideObsidianCurtain() {
        obsidianCurtain?.removeFromSuperview()
        obsidianCurtain = nil
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }
}
