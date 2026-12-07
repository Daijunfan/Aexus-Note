import SwiftUI
import AexusCore

public struct LockedNoteGateView: View {
    public let noteTitle: String
    public let passwordHint: String?
    public let biometricsEnabled: Bool
    public let accentColor: Color
    public let onUnlockWithPassword: (String) -> Bool
    public let onUnlockWithBiometrics: () async -> Bool

    @State private var password = ""
    @State private var revealPassword = false
    @State private var showHint = false
    @State private var errorMessage: String?
    @State private var shakeTrigger: CGFloat = 0
    @State private var isAuthenticatingBiometrics = false
    @FocusState private var isPasswordFocused: Bool

    public init(
        noteTitle: String, passwordHint: String?, biometricsEnabled: Bool, accentColor: Color,
        onUnlockWithPassword: @escaping (String) -> Bool, onUnlockWithBiometrics: @escaping () async -> Bool
    ) {
        self.noteTitle = noteTitle; self.passwordHint = passwordHint; self.biometricsEnabled = biometricsEnabled
        self.accentColor = accentColor; self.onUnlockWithPassword = onUnlockWithPassword; self.onUnlockWithBiometrics = onUnlockWithBiometrics
    }

    public var body: some View {
        let trimmed = noteTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        ZStack {
            AexusTokens.canvasPaper.ignoresSafeArea()
            AexusGlassCard(cornerRadius: AexusTokens.Radius.xl, padding: EdgeInsets(top: 28, leading: 28, bottom: 26, trailing: 28), accentColor: accentColor) {
                VStack(spacing: 18) {
                    AexusHeroIconBadge(systemImage: "lock.fill", accentColor: accentColor, size: 56, iconSize: 24, showAmbientGlow: true)
                        .modifier(LockShakeEffect(animatableData: shakeTrigger))
                    VStack(spacing: 6) {
                        Text(L10n.t("已锁定笔记", "Locked Note")).font(.system(size: 19, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
                        if !trimmed.isEmpty {
                            Text(trimmed).font(.system(size: 12.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk).lineLimit(1)
                                .padding(.horizontal, 10).padding(.vertical, 3).background(Capsule().fill(AexusTokens.subtleControlFill))
                        }
                        Text(L10n.t("请输入密码以查看和编辑此笔记。", "Enter your password to view and edit this note."))
                            .font(.system(size: 12.5)).foregroundStyle(AexusTokens.tertiaryInk).multilineTextAlignment(.center)
                    }
                    VStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "key.fill").font(.system(size: 12, weight: .medium)).foregroundStyle(isPasswordFocused ? accentColor : AexusTokens.tertiaryInk).frame(width: 16)
                            Group {
                                if revealPassword { TextField(L10n.t("密码", "Password"), text: $password) }
                                else { SecureField(L10n.t("密码", "Password"), text: $password) }
                            }
                            .textFieldStyle(.plain).font(.system(size: 13.5)).foregroundStyle(AexusTokens.primaryInk).focused($isPasswordFocused)
                            .onSubmit { attemptPasswordUnlock() }.onChange(of: password) { _, _ in errorMessage = nil }
                            AexusIconToolbarButton(systemImage: revealPassword ? "eye.slash" : "eye", tooltip: revealPassword ? L10n.t("隐藏密码", "Hide password") : L10n.t("显示密码", "Show password"), accentColor: accentColor, size: CGSize(width: 24, height: 24)) { revealPassword.toggle() }
                            Button(action: attemptPasswordUnlock) {
                                Image(systemName: "arrow.right.circle.fill").font(.system(size: 21, weight: .semibold)).foregroundStyle(password.isEmpty ? AexusTokens.tertiaryInk.opacity(0.45) : accentColor)
                            }.buttonStyle(AexusTactileButtonStyle(pressedScale: password.isEmpty ? 1 : 0.92, cornerRadius: 12)).disabled(password.isEmpty).aexusPointingHand(!password.isEmpty).help(L10n.t("解锁笔记 (↩)", "Unlock Note (↩)"))
                        }
                        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 6).frame(width: 288)
                        .background(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).fill(isPasswordFocused ? AexusTokens.canvasPaper : AexusTokens.subtleControlFill))
                        .overlay(RoundedRectangle(cornerRadius: AexusTokens.Radius.md, style: .continuous).strokeBorder(errorMessage != nil ? Color.red.opacity(0.75) : (isPasswordFocused ? accentColor.opacity(0.70) : AexusTokens.hairline), lineWidth: (isPasswordFocused || errorMessage != nil) ? 1.3 : 0.8))
                        .shadow(color: isPasswordFocused ? accentColor.opacity(0.12) : .clear, radius: 5, y: 1)
                        .modifier(LockShakeEffect(animatableData: shakeTrigger))

                        if let errorMessage {
                            HStack(spacing: 5) { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11.5)); Text(errorMessage).font(.system(size: 11.5, weight: .medium)) }.foregroundStyle(.red)
                        }
                        if let hint = passwordHint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                            if showHint {
                                HStack(spacing: 5) {
                                    Image(systemName: "lightbulb.fill").font(.system(size: 10.5)).foregroundStyle(accentColor)
                                    Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)")).font(.system(size: 11.5, weight: .medium)).foregroundStyle(AexusTokens.secondaryInk)
                                }.padding(.horizontal, 11).padding(.vertical, 4.5).background(Capsule().fill(AexusTokens.subtleControlFill))
                            } else {
                                AexusCapsuleButton(L10n.t("查看提示", "Show Hint"), systemImage: "questionmark.circle", variant: .ghost, isCompact: true, tooltip: L10n.t("显示密码提示", "Reveal password hint")) { withAnimation(AexusMotion.snappySpring) { showHint = true } }
                            }
                        }
                    }
                    if biometricsEnabled {
                        HairlineDivider(axis: .horizontal).frame(width: 210)
                        AexusCapsuleButton(isAuthenticatingBiometrics ? L10n.t("正在验证…", "Authenticating…") : L10n.t("使用触控 ID 解锁", "Unlock with Touch ID"), systemImage: "touchid", variant: .tinted(accent: accentColor), isDisabled: isAuthenticatingBiometrics, tooltip: L10n.t("使用触控 ID 解锁此笔记", "Unlock using Touch ID"), action: attemptBiometricUnlock)
                    }
                }
            }.frame(maxWidth: 380).padding(28)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).onAppear { isPasswordFocused = true }
    }

    private func attemptPasswordUnlock() {
        guard !password.isEmpty else { return }
        if onUnlockWithPassword(password) { password = ""; errorMessage = nil }
        else { withAnimation(AexusMotion.snappySpring) { errorMessage = L10n.t("密码不正确，请重试。", "Incorrect password — try again."); shakeTrigger += 1 }; password = ""; isPasswordFocused = true }
    }

    private func attemptBiometricUnlock() {
        guard !isAuthenticatingBiometrics else { return }
        isAuthenticatingBiometrics = true; errorMessage = nil
        Task {
            let ok = await onUnlockWithBiometrics()
            await MainActor.run {
                isAuthenticatingBiometrics = false
                if !ok { withAnimation(AexusMotion.snappySpring) { errorMessage = L10n.t("触控 ID 已取消或不可用。", "Touch ID cancelled or unavailable.") }; isPasswordFocused = true }
            }
        }
    }
}

public struct SetMasterPasswordSheet: View {
    public let onSave: (_ password: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void
    @State private var password = ""; @State private var confirmPassword = ""; @State private var hint = ""
    @State private var showPasswords = false; @State private var errorMessage: String?

    public init(onSave: @escaping (_ password: String, _ hint: String?) throws -> Void, onCancel: @escaping () -> Void) { self.onSave = onSave; self.onCancel = onCancel }
    private var isValid: Bool { !password.isEmpty && password == confirmPassword && (hint.isEmpty || hint != password) }

    public var body: some View {
        VStack(spacing: 0) {
            AexusModalHeaderBar(title: L10n.t("设置笔记密码", "Set Notes Password"), subtitle: L10n.t("设置一次主密码，用于锁定和解锁所有私密笔记。", "Create a password once to lock and unlock private notes."), systemImage: "key.fill", accentColor: AppleNotesTheme.goldenYellow) { PasswordVisibilityToggle(show: $showPasswords) }
            HairlineDivider(axis: .horizontal)
            VStack(spacing: 14) {
                AexusGlassCard(accentColor: AppleNotesTheme.goldenYellow) {
                    VStack(alignment: .leading, spacing: 14) {
                        PasswordFormSection(label: L10n.t("密码", "Password"), placeholder: L10n.t("输入密码", "Enter password"), text: $password, isSecure: !showPasswords, icon: "lock.fill", showStrength: true)
                        PasswordFormSection(label: L10n.t("确认密码", "Confirm Password"), placeholder: L10n.t("再次输入密码", "Re-enter password"), text: $confirmPassword, isSecure: !showPasswords, icon: "checkmark.shield", matchTarget: password) { if isValid { submit() } }
                        PasswordHintSection(label: L10n.t("密码提示（选填）", "Password Hint (Optional)"), placeholder: L10n.t("便于记忆的提示短语", "Helpful reminder phrase"), warning: L10n.t("提示不能与密码本身相同。", "Hint must differ from the password itself."), hint: $hint, password: password) { if isValid { submit() } }
                    }
                }
                if let errorMessage { PasswordErrorBanner(message: errorMessage) }
            }.padding(20)
            LockSheetFooter(cancelTip: L10n.t("取消密码设置", "Cancel password setup"), confirmTitle: L10n.t("设置密码", "Set Password"), confirmIcon: "checkmark.circle.fill", confirmTip: L10n.t("保存笔记主密码", "Save notes password"), accent: AppleNotesTheme.goldenYellow, accentHex: AppleNotesTheme.defaultAccentHex, isDisabled: !isValid, onCancel: onCancel, onConfirm: submit)
        }.frame(width: 460).background(AexusTokens.warmCanvasBackdrop)
    }

    private func submit() {
        guard isValid else { return }; errorMessage = nil
        let h = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try onSave(password, h.isEmpty ? nil : h) } catch { errorMessage = error.localizedDescription }
    }
}

public struct ChangeMasterPasswordSheet: View {
    public let onChange: (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void
    public let onCancel: () -> Void
    @State private var oldPassword = ""; @State private var newPassword = ""; @State private var confirmNewPassword = ""; @State private var hint = ""
    @State private var showPasswords = false; @State private var errorMessage: String?

    public init(onChange: @escaping (_ oldPassword: String, _ newPassword: String, _ hint: String?) throws -> Void, onCancel: @escaping () -> Void) { self.onChange = onChange; self.onCancel = onCancel }
    private var isValid: Bool { !oldPassword.isEmpty && !newPassword.isEmpty && newPassword == confirmNewPassword && (hint.isEmpty || hint != newPassword) }

    public var body: some View {
        VStack(spacing: 0) {
            AexusModalHeaderBar(title: L10n.t("更改笔记密码", "Change Notes Password"), subtitle: L10n.t("一步更新所有已锁定笔记的解锁密码。", "Update your password across all locked notes in one step."), systemImage: "key.horizontal.fill", accentColor: AppleNotesTheme.goldenYellow) { PasswordVisibilityToggle(show: $showPasswords) }
            HairlineDivider(axis: .horizontal)
            VStack(spacing: 14) {
                AexusGlassCard(accentColor: AppleNotesTheme.goldenYellow) {
                    VStack(alignment: .leading, spacing: 13) {
                        PasswordFormSection(label: L10n.t("当前密码", "Current Password"), placeholder: L10n.t("输入当前密码", "Enter current password"), text: $oldPassword, isSecure: !showPasswords, icon: "lock.open")
                        HairlineDivider(axis: .horizontal)
                        PasswordFormSection(label: L10n.t("新密码", "New Password"), placeholder: L10n.t("输入新密码", "Enter new password"), text: $newPassword, isSecure: !showPasswords, icon: "key.fill", showStrength: true)
                        PasswordFormSection(label: L10n.t("确认新密码", "Confirm New Password"), placeholder: L10n.t("再次输入新密码", "Re-enter new password"), text: $confirmNewPassword, isSecure: !showPasswords, icon: "checkmark.shield", matchTarget: newPassword) { if isValid { submit() } }
                        PasswordHintSection(label: L10n.t("新提示（选填）", "New Hint (Optional)"), placeholder: L10n.t("留空则清除原有提示", "Leave blank to clear hint"), warning: L10n.t("提示不能与新密码相同。", "Hint must differ from the new password."), hint: $hint, password: newPassword) { if isValid { submit() } }
                    }
                }
                if let errorMessage { PasswordErrorBanner(message: errorMessage) }
            }.padding(20)
            LockSheetFooter(cancelTip: L10n.t("取消更改密码", "Cancel password update"), confirmTitle: L10n.t("更改密码", "Change Password"), confirmIcon: "checkmark.circle.fill", confirmTip: L10n.t("应用新密码", "Apply new password"), accent: AppleNotesTheme.goldenYellow, accentHex: AppleNotesTheme.defaultAccentHex, isDisabled: !isValid, onCancel: onCancel, onConfirm: submit)
        }.frame(width: 460).background(AexusTokens.warmCanvasBackdrop)
    }

    private func submit() {
        guard isValid else { return }; errorMessage = nil
        let h = hint.trimmingCharacters(in: .whitespacesAndNewlines)
        do { try onChange(oldPassword, newPassword, h.isEmpty ? nil : h) } catch { errorMessage = error.localizedDescription }
    }
}

public struct AexusPasswordPromptSheet: View {
    public let title: String; public let subtitle: String; public let hint: String?
    public let accentColor: Color; public let accentHex: String
    public let onSubmit: (String) -> Bool; public let onCancel: () -> Void
    @State private var password = ""; @State private var revealPassword = false; @State private var showError = false; @State private var shakeTrigger: CGFloat = 0

    public init(request: PasswordPromptRequest, hint: String?, accentColor: Color, accentHex: String = AppleNotesTheme.defaultAccentHex, onSubmit: @escaping (String) -> Bool, onCancel: @escaping () -> Void) {
        self.title = request.title; self.subtitle = request.subtitle; self.hint = hint; self.accentColor = accentColor; self.accentHex = accentHex; self.onSubmit = onSubmit; self.onCancel = onCancel
    }

    public var body: some View {
        VStack(spacing: 0) {
            AexusModalHeaderBar(title: title, subtitle: subtitle, systemImage: "lock.fill", accentColor: accentColor) {
                AexusIconToolbarButton(systemImage: revealPassword ? "eye.slash" : "eye", tooltip: revealPassword ? L10n.t("隐藏密码", "Hide password") : L10n.t("显示密码", "Show password"), accentColor: accentColor, size: CGSize(width: 26, height: 26)) { revealPassword.toggle() }
            }
            HairlineDivider(axis: .horizontal)
            VStack(alignment: .leading, spacing: 12) {
                AexusStyledInputField(L10n.t("输入密码", "Enter password"), text: $password, isSecure: !revealPassword, leadingIcon: "key.fill", accentColor: accentColor, hasError: showError, onSubmit: attemptSubmit)
                    .modifier(LockShakeEffect(animatableData: shakeTrigger)).onChange(of: password) { _, _ in if showError { showError = false } }
                if let hint = hint?.trimmingCharacters(in: .whitespacesAndNewlines), !hint.isEmpty {
                    HStack(spacing: 5) { Image(systemName: "lightbulb.fill").font(.system(size: 10.5)).foregroundStyle(accentColor); Text(L10n.t("密码提示：\(hint)", "Hint: \(hint)")).font(.system(size: 11.5)).foregroundStyle(AexusTokens.secondaryInk) }
                }
                if showError {
                    HStack(spacing: 5) { Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11.5)); Text(L10n.t("密码不正确，请重试。", "Incorrect password — try again.")).font(.system(size: 11.5, weight: .medium)) }.foregroundStyle(.red)
                }
            }.padding(20)
            LockSheetFooter(cancelTip: L10n.t("取消", "Cancel"), confirmTitle: L10n.t("继续", "Continue"), confirmIcon: "arrow.right.circle.fill", confirmTip: L10n.t("确认密码", "Confirm password"), accent: accentColor, accentHex: accentHex, isDisabled: password.isEmpty, onCancel: onCancel, onConfirm: attemptSubmit)
        }.frame(width: 400).background(AexusTokens.warmCanvasBackdrop)
    }

    private func attemptSubmit() {
        guard !password.isEmpty else { return }
        if !onSubmit(password) { withAnimation(AexusMotion.snappySpring) { showError = true; shakeTrigger += 1 }; password = "" }
    }
}

private struct LockShakeEffect: GeometryEffect {
    var animatableData: CGFloat
    func effectValue(size: CGSize) -> ProjectionTransform { ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 4), y: 0)) }
}

private struct PasswordVisibilityToggle: View {
    @Binding var show: Bool
    var body: some View {
        AexusCapsuleButton(show ? L10n.t("隐藏", "Hide") : L10n.t("显示", "Show"), systemImage: show ? "eye.slash" : "eye", variant: .ghost, isCompact: true, tooltip: show ? L10n.t("隐藏已输入字符", "Hide typed characters") : L10n.t("显示已输入字符", "Reveal typed characters")) { show.toggle() }
    }
}

private struct PasswordFormSection: View {
    let label: String; let placeholder: String; @Binding var text: String; let isSecure: Bool; let icon: String
    var showStrength = false; var matchTarget: String? = nil; var onSubmit: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk); Spacer()
                if let target = matchTarget, !text.isEmpty {
                    let ok = text == target
                    HStack(spacing: 4) { Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill"); Text(ok ? L10n.t("密码一致", "Matched") : L10n.t("两次输入不一致", "Does not match")) }
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(ok ? Color(hex: "#34C759") : .red)
                }
            }
            AexusStyledInputField(placeholder, text: $text, isSecure: isSecure, leadingIcon: icon, accentColor: AppleNotesTheme.goldenYellow, hasError: matchTarget.map { !text.isEmpty && text != $0 } ?? false, onSubmit: onSubmit)
            if showStrength { PasswordStrengthMeter(password: text) }
        }
    }
}

private struct PasswordHintSection: View {
    let label: String; let placeholder: String; let warning: String; @Binding var hint: String; let password: String; let onSubmit: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(AexusTokens.primaryInk)
            AexusStyledInputField(placeholder, text: $hint, leadingIcon: "lightbulb", accentColor: AppleNotesTheme.goldenYellow, hasError: !hint.isEmpty && hint == password, onSubmit: onSubmit)
            if !hint.isEmpty && hint == password { Text(warning).font(.system(size: 11)).foregroundStyle(.orange) }
        }
    }
}

private struct PasswordErrorBanner: View {
    let message: String
    var body: some View {
        HStack(spacing: 6) { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red); Text(message).font(.system(size: 12)).foregroundStyle(.red) }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: AexusTokens.Radius.sm, style: .continuous))
    }
}

private struct LockSheetFooter: View {
    let cancelTip: String; let confirmTitle: String; let confirmIcon: String; let confirmTip: String
    let accent: Color; let accentHex: String; let isDisabled: Bool; let onCancel: () -> Void; let onConfirm: () -> Void
    var body: some View {
        AexusModalFooterBar {
            ZStack {
                Button("") { onCancel() }.buttonStyle(.plain).keyboardShortcut(.cancelAction)
                Button("") { onConfirm() }.buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(isDisabled)
            }.opacity(0).frame(width: 0, height: 0).allowsHitTesting(false)
            HStack(spacing: 10) {
                AexusCapsuleButton(L10n.t("取消", "Cancel"), shortcutHint: "Esc", variant: .ghost, tooltip: cancelTip, action: onCancel)
                AexusCapsuleButton(confirmTitle, systemImage: confirmIcon, shortcutHint: "↩", variant: .primary(accent: accent, accentHex: accentHex), isDisabled: isDisabled, tooltip: confirmTip, action: onConfirm)
            }
        }
    }
}

private struct PasswordStrengthMeter: View {
    let password: String
    private var score: Int {
        guard !password.isEmpty else { return 0 }
        let u = password.contains(where: \.isUppercase), l = password.contains(where: \.isLowercase), d = password.contains(where: \.isNumber)
        let p = (password.count >= 6 ? 1 : 0) + (password.count >= 10 ? 1 : 0) + ((u && l) || (d && (u || l)) ? 1 : 0) + (password.contains(where: { !$0.isLetter && !$0.isNumber }) || (u && l && d && password.count >= 12) ? 1 : 0)
        return max(1, min(4, p))
    }
    var body: some View {
        if !password.isEmpty {
            let info: (String, Color) = switch score {
            case 1: (L10n.t("较弱", "Weak"), .red); case 2: (L10n.t("一般", "Fair"), .orange)
            case 3: (L10n.t("良好", "Good"), Color(hex: "#E5A900")); default: (L10n.t("强", "Strong"), Color(hex: "#34C759"))
            }
            HStack(spacing: 8) {
                HStack(spacing: 4) { ForEach(1...4, id: \.self) { Capsule().fill($0 <= score ? info.1 : AexusTokens.subtleControlFill).frame(height: 4) } }
                Text(info.0).font(.system(size: 10.5, weight: .semibold, design: .rounded)).foregroundStyle(info.1).frame(width: 44, alignment: .trailing)
            }.padding(.top, 2)
        }
    }
}
