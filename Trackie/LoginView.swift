import SwiftUI

struct LoginView: View {
    @Environment(TrackieAuthSession.self) private var auth

    var body: some View {
        ZStack {
            TrackieTheme.background.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 28) {
                    Spacer(minLength: 48)

                    TrackieLogoMark()
                        .frame(width: 150, height: 150)
                        .accessibilityHidden(true)

                    VStack(spacing: 8) {
                        Text("Welcome to Trackie")
                            .font(.system(size: 34, weight: .bold, design: .rounded))
                        Text("Your tasks, habits, and progress—available wherever you sign in.")
                            .font(.subheadline)
                            .foregroundStyle(TrackieTheme.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                    }

                    TrackieCard {
                        VStack(spacing: 12) {
                            Button {
                                Task { await auth.signInWithGoogle() }
                            } label: {
                                Label("Continue with Google", systemImage: "g.circle.fill")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 50)
                            }
                            .buttonStyle(.bordered)
                            .buttonBorderShape(.roundedRectangle(radius: 13))
                            .disabled(auth.isWorking)

                            if auth.isWorking {
                                HStack(spacing: 9) {
                                    ProgressView()
                                    Text("Signing in securely…")
                                }
                                .font(.caption)
                                .foregroundStyle(TrackieTheme.secondary)
                                .padding(.top, 4)
                            }

                            if let message = auth.errorMessage {
                                Label(message, systemImage: "exclamationmark.triangle.fill")
                                    .font(.caption)
                                    .foregroundStyle(TrackieTheme.heart)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(10)
                                    .background(TrackieTheme.heart.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                            }
                        }
                    }

                    Label(
                        "Calendar access is optional and configured separately after sign-in.",
                        systemImage: "lock.shield.fill"
                    )
                    .font(.caption)
                    .foregroundStyle(TrackieTheme.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                    Spacer(minLength: 32)
                }
                .padding()
            }
        }
    }
}

private struct TrackieLogoMark: View {
    var body: some View {
        ZStack {
            Circle()
                .stroke(
                    LinearGradient(
                        colors: [
                            TrackieTheme.insight,
                            TrackieTheme.primary,
                            TrackieTheme.habit,
                            TrackieTheme.calendar
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: 9, lineCap: .round)
                )

            TrackieTCheckShape()
                .stroke(
                    LinearGradient(
                        colors: [
                            TrackieTheme.task,
                            TrackieTheme.primary,
                            TrackieTheme.habit,
                            TrackieTheme.calendar
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round, lineJoin: .round)
                )
                .padding(24)

            Circle()
                .fill(TrackieTheme.heart)
                .frame(width: 14, height: 14)
                .offset(x: 18, y: 30)
        }
        .padding(8)
        .background(
            Circle()
                .fill(TrackieTheme.card)
                .shadow(color: .black.opacity(0.1), radius: 18, y: 9)
        )
    }
}

private struct TrackieTCheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.18))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.62, y: rect.minY + rect.height * 0.18))

        path.move(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.2))
        path.addLine(to: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.62))
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.68, y: rect.minY + rect.height * 0.78),
            control1: CGPoint(x: rect.midX, y: rect.minY + rect.height * 0.72),
            control2: CGPoint(x: rect.minX + rect.width * 0.58, y: rect.minY + rect.height * 0.78)
        )
        path.addCurve(
            to: CGPoint(x: rect.minX + rect.width * 0.9, y: rect.minY + rect.height * 0.24),
            control1: CGPoint(x: rect.minX + rect.width * 0.76, y: rect.minY + rect.height * 0.78),
            control2: CGPoint(x: rect.minX + rect.width * 0.84, y: rect.minY + rect.height * 0.42)
        )
        return path
    }
}
