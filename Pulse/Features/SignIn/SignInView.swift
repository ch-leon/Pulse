import SwiftUI

/// Shown in place of the tabs when nobody is signed in.
struct SignInView: View {
    private enum Field { case email, password }

    @Environment(Theme.self) private var theme
    @State private var model: SignInModel
    @FocusState private var focus: Field?
    private let hasUnfinishedWorkout: Bool

    init(login: LoginStore, hasUnfinishedWorkout: Bool = false) {
        _model = State(initialValue: SignInModel(login: login))
        self.hasUnfinishedWorkout = hasUnfinishedWorkout
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: theme.spacing[6]) {
                VStack(alignment: .leading, spacing: theme.spacing[2]) {
                    Eyebrow("Pulse")
                    Text("Sign in.")
                        .pulseStyle(.h1)
                        .foregroundStyle(theme.ink)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("signIn.title")
                    Text(hasUnfinishedWorkout
                         ? "Your login has ended. Your workout is still here. Sign in to carry on."
                         : "Use the email and password for your Pulse account. Workouts waiting on this phone will sync once you're in.")
                        .pulseStyle(.body)
                        .foregroundStyle(theme.inkSoft)
                }
                fields
                if let message = model.errorMessage {
                    Text(message)
                        .pulseStyle(.bodyEmphasis)
                        .foregroundStyle(theme.accent2)
                        .accessibilityIdentifier("signIn.error")
                }
                Button(action: submit) {
                    Text(model.isSubmitting ? "Signing in…" : "Sign in →")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PressableButtonStyle(variant: .primary, size: .lg))
                .disabled(!model.canSubmit)
                .accessibilityIdentifier("signIn.submit")
            }
            .padding(theme.spacing[6])
        }
        .scrollDismissesKeyboard(.interactively)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bg.ignoresSafeArea())
        .onChange(of: model.errorMessage) { _, message in
            if let message { AccessibilityNotification.Announcement(message).post() }
        }
    }

    private var fields: some View {
        VStack(alignment: .leading, spacing: theme.spacing[5]) {
            field("Email") {
                TextField("Email", text: $model.email, prompt: Text(""))
                    .textContentType(.username)
                    .keyboardType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .focused($focus, equals: .email)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("signIn.email")
            }
            field("Password") {
                SecureField("Password", text: $model.password, prompt: Text(""))
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit(submit)
                    .accessibilityIdentifier("signIn.password")
            }
        }
        .disabled(model.isSubmitting)
    }

    private func field(_ label: String, @ViewBuilder input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: theme.spacing[1]) {
            // The input already carries this name for VoiceOver.
            Eyebrow(label).accessibilityHidden(true)
            input()
                .pulseStyle(.rowTitle)
                .foregroundStyle(theme.ink)
                .padding(theme.spacing[4])
                .background(theme.surface, in: RoundedRectangle(cornerRadius: theme.radiusCard))
                .overlay(RoundedRectangle(cornerRadius: theme.radiusCard).stroke(theme.inkFaint, lineWidth: 1.5))
        }
    }

    private func submit() {
        Task { await model.submit() }
    }
}

#Preview {
    SignInView(login: LoginStore(repo: InMemoryLoginRepository(signedIn: false)))
        .environment(Theme())
}
