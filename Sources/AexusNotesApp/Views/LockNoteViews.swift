import SwiftUI
import AexusCore

// MARK: - Locked Note Gate

/// Apple Notes-style lock screen displayed in the note editor pane for encrypted locked notes.
public struct LockedNoteGateView: View {
    public let noteTitle: String
    public let passwordHint: String?
    public let biometricsEnabled: Bool
    public let accentColor: Color
    public let onUnlockWithPassword: (String) -> Bool
    public let onUnlockWithBiometrics: () async -> Bool

    @State private var password: String = ""
    @State private var revealPassword: Bool = false
    @State private var showHint: Bool = false
    @State private var errorMessage: String?
    @State private var shakeTrigger: CGFloat = 0
    @State private var isAuthenticatingBiometrics: Bool = false
    @FocusState private var isPasswordFocused: Bool

    public init(
        noteTitle: String,
        passwordHint: String?,
        biometricsEnabled: Bool,
        accentColor: Color,
        onUnlockWithPassword: @escaping (String) -> Bool,
        onUnlockWithBiometrics: @escaping () async -> Bool
    ) {
        self.noteTitle = noteTitle
        self.passwordHint = passwordHint
        self.biometricsEnabled = biometricsEnabled
        self.accentColor = accentColor
        self.onUnlockWithPassword = onUnlockWithPassword
        self.onUnlockWithBiometrics = onUnlockWithBiometrics
    }

    public var body: some View {
        VStack(spacing: 18) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(0.14))
                    .frame(width: 72, height: 72)
                Image(systemName: "lock.fill")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(accentColor)
            }
            .modifier(LockShakeEffect(animatableData: shakeTrigger))

            VStack(spacing: 6) {
                Text("This Note is Locked")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)

                if !noteTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(noteTitle)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text("Enter your notes password to view and edit this encrypted note.")
                    .font(.subheadline)
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }

            VStack(spacing: 10) {
                HStack(spacing: 6) {
                    Group {
                        if revealPassword {
                            TextField("Enter Password", text: $password)
                        } else {
                            SecureField("Enter Password", text: $password)
                        }
                    }
                    .textFieldStyle(.plain)
                    .focused($isPasswordFocused)
                    .onSubmit {
                        attemptPasswordUnlock()
                    }
                    .onChange(of: password) { _, _ in
                        if errorMessage != nil {
                            errorMessage = nil
                        }
                    }

                    Button {
                        revealPassword.toggle()
                    } label: {
                        Image(systemName: revealPassword ? "eye.slash" : "eye")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(revealPassword ? "Hide Password" : "Show Password")

                    Button {
                        attemptPasswordUnlock()
                    } label: {
                        Image(systemName: "arrow.right.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(password.isEmpty ? Color.secondary.opacity(0.35) : accentColor)
                    }
                    .buttonStyle(.plain)
                    .disabled(password.isEmpty)
                    .help("Unlock Note")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(width: 280)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(
                            errorMessage != nil ? Color.red.opacity(0.75) : Color(nsColor: .separatorColor),
                            lineWidth: 1
                        )
                )
                .modifier(LockShakeEffect(animatableData: shakeTrigger))

                if let errorMessage {
                    Label(errorMessage, systemImage: "exclamationmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if let hint = passwordHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                    if showHint {
                        Text("Password Hint: \(hint)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.05), in: Capsule())
                    } else {
                        Button("Show Password Hint") {
                            withAnimation(.easeInOut(duration: 0.15)) {
                                showHint = true
                            }
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }
            }

            if biometricsEnabled {
                Divider()
                    .frame(width: 180)
                    .padding(.vertical, 2)

                Button {
                    attemptBiometricUnlock()
                } label: {
                    HStack(spacing: 8) {
                        if isAuthenticatingBiometrics {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "touchid")
                                .font(.system(size: 16, weight: .medium))
                        }
                        Text(isAuthenticatingBiometrics ? "Authenticating…" : "Unlock with Touch ID")
                            .font(.subheadline.weight(.medium))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 7)
                }
                .buttonStyle(.bordered)
                .tint(accentColor)
                .disabled(isAuthenticatingBiometrics)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .textBackgroundColor))
        .onAppear {
            isPasswordFocused = true
        }
    }

    private func attemptPasswordUnlock() {
        guard !password.isEmpty else { return }
        let unlocked = onUnlockWithPassword(password)
        if unlocked {
            password = ""
            errorMessage = nil
        } else {
            errorMessage = "Incorrect password. Please try again."
            password = ""
            withAnimation(.default) {
                shakeTrigger += 1
            }
            isPasswordFocused = true
        }
    }

    private func attemptBiometricUnlock() {
        guard !isAuthenticatingBiometrics else { return }
        isAuthenticatingBiometrics = true
        errorMessage = nil
        Task {
            let success = await onUnlockWithBiometrics()
            await MainActor.run {
                isAuthenticatingBiometrics = false
                if !success {
                    errorMessage = "Touch ID authentication failed or is unavailable."
                    isPasswordFocused = true
                }
            }
        }
    }
}

// MARK: - Set Master Password Sheet

/// Sheet for configuring the initial master password used to encrypt locked notes.
public struct SetMasterPasswordSheet: View {
    public let onSave: (_ password: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var hint: String = ""
    @State private var showPasswords: Bool = false
    @State private var errorMessage: String?

    private static let goldenAccent = Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)

    public init(
        onSave: @escaping (_ password: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Self.goldenAccent.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: "lock.shield.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(Self.goldenAccent)
                }

                Text("Set Notes Password")
                    .font(.title3.weight(.semibold))

                Text("Locked notes are protected with local AES-256-GCM encryption and excluded from full-text search. Keep your password safe — it cannot be recovered if forgotten.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Password")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button(showPasswords ? "Hide" : "Show") {
                            showPasswords.toggle()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }

                    passwordInputField("Enter Password", text: $password)
                    PasswordStrengthMeter(password: password)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Verify")
                        .font(.subheadline.weight(.medium))
                    passwordInputField("Re-enter Password", text: $confirmPassword)

                    if !confirmPassword.isEmpty && password != confirmPassword {
                        Label("Passwords do not match.", systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Hint (Optional)")
                        .font(.subheadline.weight(.medium))
                    TextField("Recommended to help you remember", text: $hint)
                        .textFieldStyle(.roundedBorder)

                    if !hint.isEmpty && hint == password {
                        Label("Your hint should not be identical to your password.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(22)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Set Password") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Self.goldenAccent)
                .disabled(!isValid)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func passwordInputField(_ placeholder: String, text: Binding<String>) -> some View {
        if showPasswords {
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        } else {
            SecureField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var isValid: Bool {
        !password.isEmpty && password == confirmPassword && (hint.isEmpty || hint != password)
    }

    private func submit() {
        guard isValid else { return }
        errorMessage = nil
        let cleanedHint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try onSave(password, cleanedHint.isEmpty ? nil : cleanedHint)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Change Master Password Sheet

/// Sheet for changing the existing master password and re-encrypting locked notes.
public struct ChangeMasterPasswordSheet: View {
    public let onChange: (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @State private var oldPassword: String = ""
    @State private var newPassword: String = ""
    @State private var confirmNewPassword: String = ""
    @State private var hint: String = ""
    @State private var showPasswords: Bool = false
    @State private var errorMessage: String?

    private static let goldenAccent = Color(.sRGB, red: 0.898, green: 0.663, blue: 0.0, opacity: 1.0)

    public init(
        onChange: @escaping (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onChange = onChange
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Self.goldenAccent.opacity(0.16))
                        .frame(width: 52, height: 52)
                    Image(systemName: "key.fill")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundStyle(Self.goldenAccent)
                }

                Text("Change Notes Password")
                    .font(.title3.weight(.semibold))

                Text("All currently locked notes will be re-encrypted atomically with your new password.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 16)

            Divider()

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Current Password")
                            .font(.subheadline.weight(.medium))
                        Spacer()
                        Button(showPasswords ? "Hide" : "Show") {
                            showPasswords.toggle()
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                    passwordInputField("Enter Current Password", text: $oldPassword)
                }

                Divider()

                VStack(alignment: .leading, spacing: 5) {
                    Text("New Password")
                        .font(.subheadline.weight(.medium))
                    passwordInputField("Enter New Password", text: $newPassword)
                    PasswordStrengthMeter(password: newPassword)
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("Verify New Password")
                        .font(.subheadline.weight(.medium))
                    passwordInputField("Re-enter New Password", text: $confirmNewPassword)

                    if !confirmNewPassword.isEmpty && newPassword != confirmNewPassword {
                        Label("New passwords do not match.", systemImage: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                }

                VStack(alignment: .leading, spacing: 5) {
                    Text("New Hint (Optional)")
                        .font(.subheadline.weight(.medium))
                    TextField("Leave blank to clear hint", text: $hint)
                        .textFieldStyle(.roundedBorder)

                    if !hint.isEmpty && hint == newPassword {
                        Label("Your hint should not be identical to your new password.", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.octagon.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.caption)
                            .foregroundStyle(.red)
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
            }
            .padding(22)

            Divider()

            HStack {
                Spacer()
                Button("Cancel") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("Change Password") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Self.goldenAccent)
                .disabled(!isValid)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .frame(width: 440)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private func passwordInputField(_ placeholder: String, text: Binding<String>) -> some View {
        if showPasswords {
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        } else {
            SecureField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private var isValid: Bool {
        !oldPassword.isEmpty
            && !newPassword.isEmpty
            && newPassword == confirmNewPassword
            && (hint.isEmpty || hint != newPassword)
    }

    private func submit() {
        guard isValid else { return }
        errorMessage = nil
        let cleanedHint = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try onChange(oldPassword, newPassword, cleanedHint.isEmpty ? nil : cleanedHint)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

// MARK: - Private Security UI Helpers

private struct LockShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let offset = 7 * sin(animatableData * .pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}

private struct PasswordStrengthMeter: View {
    let password: String

    private var score: Int {
        guard !password.isEmpty else { return 0 }
        var points = 0
        if password.count >= 6 { points += 1 }
        if password.count >= 10 { points += 1 }
        let hasUpper = password.contains(where: \.isUppercase)
        let hasLower = password.contains(where: \.isLowercase)
        let hasDigit = password.contains(where: \.isNumber)
        let hasSymbol = password.contains { !$0.isLetter && !$0.isNumber }
        if (hasUpper && hasLower) || (hasDigit && (hasUpper || hasLower)) { points += 1 }
        if hasSymbol || (hasUpper && hasLower && hasDigit && password.count >= 12) { points += 1 }
        return max(1, min(4, points))
    }

    private var label: String {
        switch score {
        case 0: return ""
        case 1: return "Weak"
        case 2: return "Fair"
        case 3: return "Good"
        default: return "Strong"
        }
    }

    private var color: Color {
        switch score {
        case 1: return .red
        case 2: return .orange
        case 3: return .yellow
        case 4: return .green
        default: return .clear
        }
    }

    var body: some View {
        if !password.isEmpty {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    ForEach(1...4, id: \.self) { level in
                        Capsule()
                            .fill(level <= score ? color : Color.primary.opacity(0.1))
                            .frame(height: 4)
                    }
                }
                Text(label)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(color)
                    .frame(width: 44, alignment: .trailing)
            }
            .padding(.top, 2)
        }
    }
}
