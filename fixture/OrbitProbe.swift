import UIKit

@main
final class OrbitProbe: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    private let field = UITextField()
    private let saved = UILabel()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        let screen = UIViewController()
        screen.view.backgroundColor = .systemBackground
        field.accessibilityIdentifier = "draft"
        field.placeholder = "Enter a short note"
        field.borderStyle = .roundedRect
        field.autocorrectionType = .no
        field.autocapitalizationType = .none
        let save = UIButton(type: .system)
        save.setTitle("Save", for: .normal)
        save.addTarget(self, action: #selector(store), for: .touchUpInside)
        saved.accessibilityIdentifier = "saved"
        saved.text = UserDefaults.standard.string(forKey: "note") ?? "Empty"
        let stack = UIStackView(arrangedSubviews: [field, save, saved])
        stack.axis = .vertical
        stack.spacing = 16
        stack.translatesAutoresizingMaskIntoConstraints = false
        screen.view.addSubview(stack)
        let safe = screen.view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: 28),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -24),
            field.heightAnchor.constraint(equalToConstant: 44),
            save.heightAnchor.constraint(equalToConstant: 44),
        ])
        window.rootViewController = screen
        window.makeKeyAndVisible()
        self.window = window
        return true
    }

    @objc private func store() {
        field.resignFirstResponder()
        UserDefaults.standard.set(field.text, forKey: "note")
        saved.text = field.text
    }
}
