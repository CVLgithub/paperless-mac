import AppKit
import PaperlessCore

final class LoginWindowController: NSWindowController {
    private let state: AppState
    /// Gets the new login and the token that was kept for this server before.
    private let onAuthenticated: (PaperlessSession, String?) -> Void
    private let onOpenDemo: () -> Void

    private let root = NSStackView()
    private let serverField = FocusReportingTextField()
    private let usernameField = FocusReportingTextField()
    private let passwordField = FocusReportingSecureField()
    private let totpCheckbox = RoundCheckbox(title: "Zwei-Faktor-Code (TOTP) eingeben")
    private let totpField = FocusReportingTextField()
    private lazy var totpRow = FormFieldView(
        totpField, placeholder: "6-stelliger Authenticator-Code", accessibilityLabel: "Authenticator-Code"
    )
    private let errorBanner = LoginErrorBannerView()
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private let statusLabel = NSTextField(labelWithString: "")
    private let loginButton = PillTextButton(title: "Anmelden", primary: true)
    private let demoButton = PillTextButton(title: "Demo-Ansicht", primary: false)
    private let cancelButton = PillTextButton(title: "Abbrechen", primary: false)

    private var activeTask: URLSessionDataTask?
    private var showsCancel: Bool

    init(
        state: AppState,
        showsCancel: Bool,
        onAuthenticated: @escaping (PaperlessSession, String?) -> Void,
        onOpenDemo: @escaping () -> Void
    ) {
        self.state = state
        self.showsCancel = showsCancel
        self.onAuthenticated = onAuthenticated
        self.onOpenDemo = onOpenDemo

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 440, height: 520),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        panel.title = "Mit Paperless-ngx verbinden"
        panel.isFloatingPanel = false
        panel.hidesOnDeactivate = false
        panel.backgroundColor = RedesignTheme.bgSurface
        panel.contentView = LoginBackgroundView()
        super.init(window: panel)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let contentView = window?.contentView else { return }
        contentView.wantsLayer = true

        root.orientation = .vertical
        root.alignment = .leading
        root.spacing = 12
        root.edgeInsets = NSEdgeInsets(top: 20, left: 24, bottom: 20, right: 24)
        root.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(root)

        // The window follows its content; until then nothing is stretched to fill it.
        let bottom = root.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        bottom.priority = .defaultLow
        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: contentView.topAnchor),
            root.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            root.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            bottom
        ])

        // Header
        let heading = NSTextField(labelWithString: "Paperless-ngx Anmeldung")
        heading.font = NSFont.systemFont(ofSize: 18, weight: .bold)
        heading.textColor = RedesignTheme.textPrimary
        root.addArrangedSubview(heading)

        let subtitle = NSTextField(wrappingLabelWithString: "Verbindung via Paperless-API v10 · Dein API-Token wird ausschließlich im macOS-Schlüsselbund gespeichert.")
        subtitle.font = NSFont.systemFont(ofSize: 12)
        subtitle.textColor = RedesignTheme.textSecondary
        subtitle.preferredMaxLayoutWidth = Self.fieldWidth
        root.addArrangedSubview(subtitle)
        subtitle.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true

        // Server URL
        serverField.stringValue = state.preferences.serverURL
        root.addArrangedSubview(makeLabeledField(title: "Server-Adresse", field: serverField, placeholder: "https://paperless.pi"))

        // Username
        // The name kept in the preferences may be the one shown in the app, which is no login.
        let loginName = state.isDemoMode ? nil : state.uiSettings?.user.username
        usernameField.stringValue = loginName ?? state.preferences.username ?? ""
        root.addArrangedSubview(makeLabeledField(title: "Benutzername", field: usernameField, placeholder: "Benutzername"))

        // Password
        passwordField.target = self
        passwordField.action = #selector(loginClicked)
        root.addArrangedSubview(makeLabeledField(title: "Passwort", field: passwordField, placeholder: "Passwort"))

        // TOTP Toggle & Field
        totpCheckbox.target = self
        totpCheckbox.action = #selector(totpToggleChanged)
        root.addArrangedSubview(totpCheckbox)

        totpRow.isHidden = true
        totpField.target = self
        totpField.action = #selector(loginClicked)
        totpRow.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
        root.addArrangedSubview(totpRow)

        // Error box
        errorBanner.wantsLayer = true
        errorBanner.layer?.cornerRadius = 10
        errorBanner.layer?.borderWidth = 1
        errorBanner.applyColors()
        errorBanner.isHidden = true
        errorBanner.translatesAutoresizingMaskIntoConstraints = false
        root.addArrangedSubview(errorBanner)
        errorBanner.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true

        errorLabel.font = NSFont.systemFont(ofSize: 12)
        errorLabel.textColor = RedesignTheme.danger
        errorLabel.preferredMaxLayoutWidth = Self.fieldWidth - 20
        errorLabel.translatesAutoresizingMaskIntoConstraints = false
        errorBanner.addSubview(errorLabel)
        NSLayoutConstraint.activate([
            errorLabel.topAnchor.constraint(equalTo: errorBanner.topAnchor, constant: 8),
            errorLabel.bottomAnchor.constraint(equalTo: errorBanner.bottomAnchor, constant: -8),
            errorLabel.leadingAnchor.constraint(equalTo: errorBanner.leadingAnchor, constant: 10),
            errorLabel.trailingAnchor.constraint(equalTo: errorBanner.trailingAnchor, constant: -10)
        ])

        statusLabel.font = NSFont.systemFont(ofSize: 12)
        statusLabel.textColor = RedesignTheme.textSecondary
        statusLabel.isHidden = true
        root.addArrangedSubview(statusLabel)

        // Footer Buttons
        let buttonRow = NSStackView()
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8
        buttonRow.translatesAutoresizingMaskIntoConstraints = false

        demoButton.target = self
        demoButton.action = #selector(demoClicked)
        buttonRow.addArrangedSubview(demoButton)

        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        buttonRow.addArrangedSubview(spacer)

        if showsCancel {
            cancelButton.target = self
            cancelButton.action = #selector(cancelClicked)
            cancelButton.keyEquivalent = "\u{1b}"
            buttonRow.addArrangedSubview(cancelButton)
        }

        loginButton.target = self
        loginButton.action = #selector(loginClicked)
        loginButton.keyEquivalent = "\r"
        buttonRow.addArrangedSubview(loginButton)

        root.addArrangedSubview(buttonRow)
        buttonRow.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
        fitWindow()
    }

    /// Makes the window as high as its content. The upper edge stays where it is.
    private func fitWindow() {
        guard let window = window, let contentView = window.contentView else { return }
        let height = ceil(root.fittingSize.height)
        guard height != contentView.bounds.height else { return }
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: contentView.bounds.width, height: height))
        frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
        window.setFrame(frame, display: true)
    }

    private static let fieldWidth: CGFloat = 392

    private func makeLabeledField(title: String, field: NSTextField & FocusReporting, placeholder: String) -> NSStackView {
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4

        let label = NSTextField(labelWithString: title)
        label.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        label.textColor = RedesignTheme.textSecondary
        stack.addArrangedSubview(label)

        let row = FormFieldView(field, placeholder: placeholder, accessibilityLabel: title)
        row.widthAnchor.constraint(equalToConstant: Self.fieldWidth).isActive = true
        stack.addArrangedSubview(row)
        return stack
    }

    @objc private func totpToggleChanged() {
        totpRow.isHidden = (totpCheckbox.state != .on)
        fitWindow()
        if !totpRow.isHidden {
            window?.makeFirstResponder(totpField)
        }
    }

    @objc private func demoClicked() {
        activeTask?.cancel()
        closeSheetOrWindow()
        onOpenDemo()
    }

    @objc private func cancelClicked() {
        activeTask?.cancel()
        closeSheetOrWindow()
    }

    @objc private func loginClicked() {
        let serverURL = PaperlessSession.normalizeServerURL(serverField.stringValue)
        let username = usernameField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = passwordField.stringValue
        let code = totpRow.isHidden ? nil : totpField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !serverURL.isEmpty, !username.isEmpty, !password.isEmpty else {
            showError("Bitte Server-Adresse, Benutzername und Passwort eingeben.")
            return
        }

        hideError()
        setBusy(true)

        activeTask?.cancel()
        activeTask = state.apiClient.obtainToken(
            serverURL: serverURL,
            username: username,
            password: password,
            totpCode: code
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.setBusy(false)

                switch result {
                case .success(let token):
                    let formerToken = self.state.tokenStore.loadToken(forServer: serverURL)
                    do {
                        try self.state.tokenStore.saveToken(token, forServer: serverURL)
                    } catch {
                        self.showError("Token konnte nicht im Schlüsselbund gespeichert werden: \(error.localizedDescription)")
                        return
                    }
                    self.passwordField.stringValue = ""
                    self.totpField.stringValue = ""
                    let session = PaperlessSession(serverURL: serverURL, token: token, username: username)
                    self.closeSheetOrWindow()
                    let finish = self.onAuthenticated
                    // Questions may follow that wait for the answer. In a block of the main queue nothing
                    // else in that queue would get its turn until then.
                    RunLoop.main.perform { finish(session, formerToken) }

                case .failure(let loginError):
                    if loginError.kind == .mfaRequired || loginError.kind == .mfaInvalid {
                        self.totpCheckbox.state = .on
                        self.totpRow.isHidden = false
                        self.window?.makeFirstResponder(self.totpField)
                    } else {
                        self.window?.makeFirstResponder(self.passwordField)
                    }
                    self.showError(loginError.message)
                }
            }
        }
    }

    private func setBusy(_ busy: Bool) {
        loginButton.isEnabled = !busy
        demoButton.isEnabled = !busy
        serverField.isEnabled = !busy
        usernameField.isEnabled = !busy
        passwordField.isEnabled = !busy
        totpField.isEnabled = !busy
        statusLabel.isHidden = !busy
        statusLabel.stringValue = busy ? "Verbindung zu Paperless wird geprüft …" : ""
        fitWindow()
    }

    private func showError(_ message: String) {
        errorBanner.isHidden = false
        errorLabel.stringValue = message
        fitWindow()
    }

    private func hideError() {
        errorBanner.isHidden = true
        errorLabel.stringValue = ""
    }

    private func closeSheetOrWindow() {
        if let win = window, let parent = win.sheetParent {
            parent.endSheet(win)
        } else {
            window?.close()
        }
    }
}

/// The ground of every other dialog. A sheet does not take the color of its window, and the grey of the
/// system would swallow the fields.
private final class LoginBackgroundView: NSView {
    override func draw(_ dirtyRect: NSRect) {
        RedesignTheme.bgSurface.setFill()
        dirtyRect.fill()
    }
}

private final class LoginErrorBannerView: NSView {
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    func applyColors() {
        layer?.backgroundColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerSoft, for: effectiveAppearance)
        layer?.borderColor = RedesignTheme.resolveCGColor(RedesignTheme.dangerBorder, for: effectiveAppearance)
    }
}
