import SwiftUI

struct LockScreen: View {
    @Environment(AppLock.self) private var lock

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            VStack(spacing: 18) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 48))
                    .foregroundStyle(.purple)
                Text("HomeDrop заблокирован").font(.title2.bold())
                Text("Подтвердите личность, чтобы открыть приложение.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Разблокировать") { Task { await lock.unlock() } }
                    .homeDropActionStyle()
                    .disabled(lock.isAuthenticating)
                if let error = lock.error {
                    Text(error).font(.footnote).foregroundStyle(.secondary)
                }
            }
            .padding()
        }
        .task { await lock.unlock() }
    }
}
