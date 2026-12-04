import SwiftUI
import AexusCore

// MARK: - Locked Note Gate

/// Refined Sequoia Light Paper & Dark Aqua lock gate card with tactile focus ring,
/// damped horizontal shake feedback, smooth hint reveal, and Touch ID unlock pill.
public struct LockedNoteGateView: View {
    public let noteTitle: String
    public let passwordHint: String?
    public let biometricsEnabled: Bool
    public let accentColor: Color
    public let onUnlockWithPassword: (String) -> Bool
    public let onUnlockWithBiometrics: () async -> Bool

    private enum LockGateError {
        case incorrectPassword
        case biometricsFailed

        var message: String {
            switch self {
            case .incorrectPassword:
                return L10n.t("密码不正确，请重试。", "Incorrect password — try again.")
            case .biometricsFailed:
                return L10n.t("触控 ID 已取消或不可用。", "Touch ID cancelled or unavailable.")
            }
        }
    }

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var password: String = ""
    @State private var revealPassword: Bool = false
    @State private var showHint: Bool = false
    @State private var errorState: LockGateError?
    @State private var shakeTrigger: CGFloat = 0
    @State private var isAuthenticatingBiometrics: Bool = false
    @State private var isFieldHovered: Bool = false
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
        let _ = l10n.language
        let trimmedTitle = noteTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        ZStack {
            AexusTokens.canvasPaper
                .ignoresSafeArea()

            AexusGlassCard(
                cornerRadius: AexusTokens.Radius.xl,
                padding: EdgeInsets(top: 28, leading: 28, bottom: 26, trailing: 28),
                accentColor: accentColor
            ) {
                VStack(spacing: 18) {
                    AexusHeroIconBadge(
                        systemImage: "lock.fill",
                        accentColor: accentColor,
                        size: 56,
                        iconSize: 24,
                        showAmbientGlow: true
                    )
                    .modifier(LockShakeEffect(animatableData: shakeTrigger))

                    VStack(spacing: 6) {
                        Text(L10n.t("已锁定笔记", "Locked Note"))
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(AexusTokens.primaryInk)

                        if !trimmedTitle.isEmpty {
                            Text(trimmedTitle)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(AexusTokens.secondaryInk)
                                .lineLimit(1)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(
                                    Capsule()
                                        .fill(AexusTokens.subtleControlFill)
                                )
                        }

                        Text(L10n.t("请输入密码以查看和编辑此笔记。", "Enter your password to view and edit this note."))
                            .font(.system(size: 12.5))
                            .foregroundStyle(AexusTokens.tertiaryInk)
                            .multilineTextAlignment(.center)
                    }

                    VStack(spacing: 10) {
                        // Tactile Password Capsule Field
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(isPasswordFocused ? accentColor : AexusTokens.tertiaryInk)
                                .frame(width: 16)

                            Group {
                                if revealPassword {
                                    TextField(L10n.t("密码", "Password"), text: $password)
                                } else {
                                    SecureField(L10n.t("密码", "Password"), text: $password)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 13.5))
                            .foregroundStyle(AexusTokens.primaryInk)
                            .focused($isPasswordFocused)
                            .onSubmit {
                                attemptPasswordUnlock()
                            }
                            .onChange(of: password) { _, _ in
                                if errorState != nil {
                                    withAnimation(AexusMotion.microHover) {
                                        errorState = nil
                                    }
                                }
                            }

                            AexusIconToolbarButton(
                                systemImage: revealPassword ? "eye.slash" : "eye",
                                tooltip: revealPassword ? L10n.t("隐藏密码", "Hide password") : L10n.t("显示密码", "Show password"),
                                accentColor: accentColor,
                                size: CGSize(width: 24, height: 24)
                            ) {
                                revealPassword.toggle()
                            }

                            Button {
                                attemptPasswordUnlock()
                            } label: {
                                Image(systemName: "arrow.right.circle.fill")
                                    .font(.system(size: 21, weight: .semibold))
                                    .foregroundStyle(password.isEmpty ? AexusTokens.tertiaryInk.opacity(0.45) : accentColor)
                            }
                            .buttonStyle(AexusTactileButtonStyle(pressedScale: password.isEmpty ? 1.0 : 0.92, cornerRadius: 12))
                            .disabled(password.isEmpty)
                            .aexusPointingHand(!password.isEmpty)
                            .help(L10n.t("解锁笔记 (↩)", "Unlock Note (↩)"))
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 7)
                        .padding(.vertical, 6)
                        .frame(width: 288)
                        .background(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                .fill(isPasswordFocused ? AexusTokens.canvasPaper : AexusTokens.subtleControlFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous)
                                .strokeBorder(
                                    errorState != nil
                                        ? Color.red.opacity(0.75)
                                        : (isPasswordFocused ? accentColor.opacity(0.70) : (isFieldHovered ? AexusTokens.glassBorder : AexusTokens.hairline)),
                                    lineWidth: (isPasswordFocused || errorState != nil) ? 1.3 : 0.8
                                )
                        )
                        .shadow(color: isPasswordFocused ? accentColor.opacity(0.12) : .clear, radius: 5, x: 0, y: 1)
                        .modifier(LockShakeEffect(animatableData: shakeTrigger))
                        .onHover { isFieldHovered = $0 }
                        .animation(AexusMotion.microHover, value: isFieldHovered)
                        .animation(AexusMotion.snappySpring, value: isPasswordFocused)

                        if let errorState {
                            HStack(spacing: 5) {
                                Image(systemName: "exclamationmark.circle.fill")
                                    .font(.system(size: 11.5))
                                Text(errorState.message)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                            .foregroundStyle(.red)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }

                        if let hint = passwordHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                            if showHint {
                                HStack(spacing: 5) {
                                    Image(systemName: "lightbulb.fill")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(accentColor)
                                    Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)"))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .foregroundStyle(AexusTokens.secondaryInk)
                                }
                                .padding(.horizontal, 11)
                                .padding(.vertical, 4.5)
                                .background(Capsule().fill(AexusTokens.subtleControlFill))
                                .transition(.scale(scale: 0.95).combined(with: .opacity))
                            } else {
                                AexusCapsuleButton(
                                    L10n.t("查看提示", "Show Hint"),
                                    systemImage: "questionmark.circle",
                                    variant: .ghost,
                                    isCompact: true,
                                    tooltip: L10n.t("显示密码提示", "Reveal password hint")
                                ) {
                                    withAnimation(AexusMotion.snappySpring) {
                                        showHint = true
                                    }
                                }
                            }
                        }
                    }

                    if biometricsEnabled {
                        HairlineDivider(axis: .horizontal)
                            .frame(width: 210)

                        AexusCapsuleButton(
                            isAuthenticatingBiometrics
                                ? L10n.t("正在验证…", "Authenticating…")
                                : L10n.t("使用触控 ID 解锁", "Unlock with Touch ID"),
                            systemImage: "touchid",
                            variant: .tinted(accent: accentColor),
                            isDisabled: isAuthenticatingBiometrics,
                            tooltip: L10n.t("使用触控 ID 解锁此笔记", "Unlock using Touch ID")
                        ) {
                            attemptBiometricUnlock()
                        }
                    }
                }
            }
            .frame(maxWidth: 380)
            .padding(28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            isPasswordFocused = true
        }
    }

    private func attemptPasswordUnlock() {
        guard !password.isEmpty else { return }
        let unlocked = onUnlockWithPassword(password)
        if unlocked {
            password = ""
            errorState = nil
        } else {
            withAnimation(AexusMotion.snappySpring) {
                errorState = .incorrectPassword
                shakeTrigger += 1
            }
            password = ""
            isPasswordFocused = true
        }
    }

    private func attemptBiometricUnlock() {
        guard !isAuthenticatingBiometrics else { return }
        isAuthenticatingBiometrics = true
        errorState = nil
        Task {
            let success = await onUnlockWithBiometrics()
            await MainActor.run {
                isAuthenticatingBiometrics = false
                if !success {
                    withAnimation(AexusMotion.snappySpring) {
                        errorState = .biometricsFailed
                    }
                    isPasswordFocused = true
                }
            }
        }
    }
}

// MARK: - Set Master Password Sheet

/// Clean modal sheet for configuring a notes password with animated strength meter and tactile controls.
public struct SetMasterPasswordSheet: View {
    public let onSave: (_ password: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var password: String = ""
    @State private var confirmPassword: String = ""
    @State private var hint: String = ""
    @State private var showPasswords: Bool = false
    @State private var errorMessage: String?

    private static let goldenAccentHex = AppleNotesTheme.defaultAccentHex
    private static let goldenAccent = AppleNotesTheme.goldenYellow

    public init(
        onSave: @escaping (_ password: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            AexusModalHeaderBar(
                title: L10n.t("设置笔记密码", "Set Notes Password"),
                subtitle: L10n.t("设置一次主密码，用于锁定和解锁所有私密笔记。", "Create a password once to lock and unlock private notes."),
                systemImage: "key.fill",
                accentColor: Self.goldenAccent
            ) {
                AexusCapsuleButton(
                    showPasswords ? L10n.t("隐藏", "Hide") : L10n.t("显示", "Show"),
                    systemImage: showPasswords ? "eye.slash" : "eye",
                    variant: .ghost,
                    isCompact: true,
                    tooltip: showPasswords ? L10n.t("隐藏已输入字符", "Hide typed characters") : L10n.t("显示已输入字符", "Reveal typed characters")
                ) {
                    showPasswords.toggle()
                }
            }

            HairlineDivider(axis: .horizontal)

            VStack(spacing: 14) {
                AexusGlassCard(accentColor: Self.goldenAccent) {
                    VStack(alignment: .leading, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("密码", "Password"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusStyledInputField(
                                L10n.t("输入密码", "Enter password"),
                                text: $password,
                                isSecure: !showPasswords,
                                leadingIcon: "lock.fill",
                                accentColor: Self.goldenAccent
                            )

                            PasswordStrengthMeter(password: password)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L10n.t("确认密码", "Confirm Password"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(AexusTokens.primaryInk)
                                Spacer()
                                if !confirmPassword.isEmpty {
                                    HStack(spacing: 4) {
                                        Image(systemName: password == confirmPassword ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        Text(password == confirmPassword ? L10n.t("密码一致", "Matched") : L10n.t("两次输入不一致", "Does not match"))
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(password == confirmPassword ? Color(hex: "#34C759") : .red)
                                }
                            }

                            AexusStyledInputField(
                                L10n.t("再次输入密码", "Re-enter password"),
                                text: $confirmPassword,
                                isSecure: !showPasswords,
                                leadingIcon: "checkmark.shield",
                                accentColor: Self.goldenAccent,
                                hasError: !confirmPassword.isEmpty && password != confirmPassword
                            ) {
                                if isValid { submit() }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("密码提示（选填）", "Password Hint (Optional)"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusStyledInputField(
                                L10n.t("便于记忆的提示短语", "Helpful reminder phrase"),
                                text: $hint,
                                leadingIcon: "lightbulb",
                                accentColor: Self.goldenAccent,
                                hasError: !hint.isEmpty && hint == password
                            ) {
                                if isValid { submit() }
                            }

                            if !hint.isEmpty && hint == password {
                                Text(L10n.t("提示不能与密码本身相同。", "Hint must differ from the password itself."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                }
            }
            .padding(20)

            AexusModalFooterBar {
                ZStack {
                    Button("") { onCancel() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button("") { submit() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isValid)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                HStack(spacing: 10) {
                    AexusCapsuleButton(
                        L10n.t("取消", "Cancel"),
                        shortcutHint: "Esc",
                        variant: .ghost,
                        tooltip: L10n.t("取消密码设置", "Cancel password setup")
                    ) {
                        onCancel()
                    }

                    AexusCapsuleButton(
                        L10n.t("设置密码", "Set Password"),
                        systemImage: "checkmark.circle.fill",
                        shortcutHint: "↩",
                        variant: .primary(accent: Self.goldenAccent, accentHex: Self.goldenAccentHex),
                        isDisabled: !isValid,
                        tooltip: L10n.t("保存笔记主密码", "Save notes password")
                    ) {
                        submit()
                    }
                }
            }
        }
        .frame(width: 460)
        .background(AexusTokens.warmCanvasBackdrop)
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

/// Clean modal sheet for updating an existing notes password.
public struct ChangeMasterPasswordSheet: View {
    public let onChange: (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var oldPassword: String = ""
    @State private var newPassword: String = ""
    @State private var confirmNewPassword: String = ""
    @State private var hint: String = ""
    @State private var showPasswords: Bool = false
    @State private var errorMessage: String?

    private static let goldenAccentHex = AppleNotesTheme.defaultAccentHex
    private static let goldenAccent = AppleNotesTheme.goldenYellow

    public init(
        onChange: @escaping (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.onChange = onChange
        self.onCancel = onCancel
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            AexusModalHeaderBar(
                title: L10n.t("更改笔记密码", "Change Notes Password"),
                subtitle: L10n.t("一步更新所有已锁定笔记的解锁密码。", "Update your password across all locked notes in one step."),
                systemImage: "key.horizontal.fill",
                accentColor: Self.goldenAccent
            ) {
                AexusCapsuleButton(
                    showPasswords ? L10n.t("隐藏", "Hide") : L10n.t("显示", "Show"),
                    systemImage: showPasswords ? "eye.slash" : "eye",
                    variant: .ghost,
                    isCompact: true,
                    tooltip: showPasswords ? L10n.t("隐藏已输入字符", "Hide typed characters") : L10n.t("显示已输入字符", "Reveal typed characters")
                ) {
                    showPasswords.toggle()
                }
            }

            HairlineDivider(axis: .horizontal)

            VStack(spacing: 14) {
                AexusGlassCard(accentColor: Self.goldenAccent) {
                    VStack(alignment: .leading, spacing: 13) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("当前密码", "Current Password"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusStyledInputField(
                                L10n.t("输入当前密码", "Enter current password"),
                                text: $oldPassword,
                                isSecure: !showPasswords,
                                leadingIcon: "lock.open",
                                accentColor: Self.goldenAccent
                            )
                        }

                        HairlineDivider(axis: .horizontal)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("新密码", "New Password"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusStyledInputField(
                                L10n.t("输入新密码", "Enter new password"),
                                text: $newPassword,
                                isSecure: !showPasswords,
                                leadingIcon: "key.fill",
                                accentColor: Self.goldenAccent
                            )

                            PasswordStrengthMeter(password: newPassword)
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(L10n.t("确认新密码", "Confirm New Password"))
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(AexusTokens.primaryInk)
                                Spacer()
                                if !confirmNewPassword.isEmpty {
                                    HStack(spacing: 4) {
                                        Image(systemName: newPassword == confirmNewPassword ? "checkmark.circle.fill" : "xmark.circle.fill")
                                        Text(newPassword == confirmNewPassword ? L10n.t("密码一致", "Matched") : L10n.t("两次输入不一致", "Does not match"))
                                    }
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(newPassword == confirmNewPassword ? Color(hex: "#34C759") : .red)
                                }
                            }

                            AexusStyledInputField(
                                L10n.t("再次输入新密码", "Re-enter new password"),
                                text: $confirmNewPassword,
                                isSecure: !showPasswords,
                                leadingIcon: "checkmark.shield",
                                accentColor: Self.goldenAccent,
                                hasError: !confirmNewPassword.isEmpty && newPassword != confirmNewPassword
                            ) {
                                if isValid { submit() }
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text(L10n.t("新提示（选填）", "New Hint (Optional)"))
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(AexusTokens.primaryInk)

                            AexusStyledInputField(
                                L10n.t("留空则清除原有提示", "Leave blank to clear hint"),
                                text: $hint,
                                leadingIcon: "lightbulb",
                                accentColor: Self.goldenAccent,
                                hasError: !hint.isEmpty && hint == newPassword
                            ) {
                                if isValid { submit() }
                            }

                            if !hint.isEmpty && hint == newPassword {
                                Text(L10n.t("提示不能与新密码相同。", "Hint must differ from the new password."))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.orange)
                            }
                        }
                    }
                }

                if let errorMessage {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(errorMessage)
                            .font(.system(size: 12))
                            .foregroundStyle(.red)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
                }
            }
            .padding(20)

            AexusModalFooterBar {
                ZStack {
                    Button("") { onCancel() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button("") { submit() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!isValid)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                HStack(spacing: 10) {
                    AexusCapsuleButton(
                        L10n.t("取消", "Cancel"),
                        shortcutHint: "Esc",
                        variant: .ghost,
                        tooltip: L10n.t("取消更改密码", "Cancel password update")
                    ) {
                        onCancel()
                    }

                    AexusCapsuleButton(
                        L10n.t("更改密码", "Change Password"),
                        systemImage: "checkmark.circle.fill",
                        shortcutHint: "↩",
                        variant: .primary(accent: Self.goldenAccent, accentHex: Self.goldenAccentHex),
                        isDisabled: !isValid,
                        tooltip: L10n.t("应用新密码", "Apply new password")
                    ) {
                        submit()
                    }
                }
            }
        }
        .frame(width: 460)
        .background(AexusTokens.warmCanvasBackdrop)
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

// MARK: - Private Motion & Meter Helpers

private struct LockShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let offset = 7 * sin(animatableData * .pi * 4)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}

private struct PasswordStrengthMeter: View {
    let password: String

    @ObservedObject private var l10n = AexusLocalization.shared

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
        case 1: return L10n.t("较弱", "Weak")
        case 2: return L10n.t("一般", "Fair")
        case 3: return L10n.t("良好", "Good")
        default: return L10n.t("强", "Strong")
        }
    }

    private var color: Color {
        switch score {
        case 1: return .red
        case 2: return .orange
        case 3: return Color(hex: "#E5A900")
        case 4: return Color(hex: "#34C759")
        default: return .clear
        }
    }

    var body: some View {
        let _ = l10n.language
        if !password.isEmpty {
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach(1...4, id: \.self) { level in
                        Capsule()
                            .fill(level <= score ? color : AexusTokens.subtleControlFill)
                            .frame(height: 4)
                    }
                }
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(color)
                    .frame(width: 44, alignment: .trailing)
            }
            .padding(.top, 2)
            .animation(AexusMotion.snappySpring, value: score)
        }
    }
}


// MARK: - Password Prompt Verification Sheet (`AexusPasswordPromptSheet`)

/// Drop-in commercial modal sheet for quick password confirmation (Lock Note / Remove Lock),
/// replacing raw system roundedBorder dialogs with damped shake feedback and frosted chrome.
public struct AexusPasswordPromptSheet: View {
    public let title: String
    public let subtitle: String
    public let hint: String?
    public let accentColor: Color
    public let accentHex: String
    public let onSubmit: (String) -> Bool
    public let onCancel: () -> Void

    @ObservedObject private var l10n = AexusLocalization.shared
    @State private var password: String = ""
    @State private var revealPassword: Bool = false
    @State private var showError: Bool = false
    @State private var shakeTrigger: CGFloat = 0

    public init(
        request: PasswordPromptRequest,
        hint: String?,
        accentColor: Color,
        accentHex: String = AppleNotesTheme.defaultAccentHex,
        onSubmit: @escaping (String) -> Bool,
        onCancel: @escaping () -> Void
    ) {
        self.title = request.title
        self.subtitle = request.subtitle
        self.hint = hint
        self.accentColor = accentColor
        self.accentHex = accentHex
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        let _ = l10n.language
        VStack(spacing: 0) {
            AexusModalHeaderBar(
                title: title,
                subtitle: subtitle,
                systemImage: "lock.fill",
                accentColor: accentColor
            ) {
                AexusIconToolbarButton(
                    systemImage: revealPassword ? "eye.slash" : "eye",
                    tooltip: revealPassword ? L10n.t("隐藏密码", "Hide password") : L10n.t("显示密码", "Show password"),
                    accentColor: accentColor,
                    size: CGSize(width: 26, height: 26)
                ) {
                    revealPassword.toggle()
                }
            }

            HairlineDivider(axis: .horizontal)

            VStack(alignment: .leading, spacing: 12) {
                AexusStyledInputField(
                    L10n.t("输入密码", "Enter password"),
                    text: $password,
                    isSecure: !revealPassword,
                    leadingIcon: "key.fill",
                    accentColor: accentColor,
                    hasError: showError
                ) {
                    attemptSubmit()
                }
                .modifier(LockShakeEffect(animatableData: shakeTrigger))
                .onChange(of: password) { _, _ in
                    if showError {
                        showError = false
                    }
                }

                if let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "lightbulb.fill")
                            .font(.system(size: 10.5))
                            .foregroundStyle(accentColor)
                        Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)"))
                            .font(.system(size: 11.5))
                            .foregroundStyle(AexusTokens.secondaryInk)
                    }
                }

                if showError {
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.system(size: 11.5))
                        Text(L10n.t("密码不正确，请重试。", "Incorrect password — try again."))
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(.red)
                }
            }
            .padding(20)

            AexusModalFooterBar {
                ZStack {
                    Button("") { onCancel() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                    Button("") { attemptSubmit() }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.defaultAction)
                        .disabled(password.isEmpty)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)

                HStack(spacing: 10) {
                    AexusCapsuleButton(
                        L10n.t("取消", "Cancel"),
                        shortcutHint: "Esc",
                        variant: .ghost,
                        tooltip: L10n.t("取消", "Cancel")
                    ) {
                        onCancel()
                    }

                    AexusCapsuleButton(
                        L10n.t("继续", "Continue"),
                        systemImage: "arrow.right.circle.fill",
                        shortcutHint: "↩",
                        variant: .primary(accent: accentColor, accentHex: accentHex),
                        isDisabled: password.isEmpty,
                        tooltip: L10n.t("确认密码", "Confirm password")
                    ) {
                        attemptSubmit()
                    }
                }
            }
        }
        .frame(width: 400)
        .background(AexusTokens.warmCanvasBackdrop)
    }

    private func attemptSubmit() {
        guard !password.isEmpty else { return }
        let ok = onSubmit(password)
        if !ok {
            withAnimation(AexusMotion.snappySpring) {
                showError = true
                shakeTrigger += 1
            }
            password = ""
        }
    }
}
