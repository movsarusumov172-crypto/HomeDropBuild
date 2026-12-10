import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = "system"
    @Environment(CloudConnection.self) private var connection
    @Environment(MediaBackup.self) private var backup
    @State private var address = ""
    @State private var deviceName = ""
    @State private var password = ""
    @State private var claimExisting = false

    var body: some View {
        Form {
            Section("Подключение") {
                LabeledContent("NAS", value: "192.168.0.130")
                LabeledContent(
                    "HomeDrop", value: connection.isConnected ? "Подключён" : "Нет связи"
                )
                TextField("Адрес сервера HomeDrop", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Подключиться") {
                    connection.address = address
                    Task { await connection.connect() }
                }
                TextField("Имя нового устройства", text: $deviceName)
                Toggle("Использовать существующую папку", isOn: $claimExisting)
                SecureField("Пароль папки, если установлен", text: $password)
                Button("Зарегистрировать устройство") {
                    connection.address = address
                    Task {
                        await connection.register(
                            name: deviceName, claimExisting: claimExisting, password: password
                        )
                        password = ""
                    }
                }
                .disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Разблокировать папку") {
                    connection.address = address
                    Task {
                        await connection.unlock(password: password)
                        password = ""
                    }
                }
                .disabled(password.isEmpty)
                if let error = connection.errorMessage {
                    Text(error).foregroundStyle(.red)
                }
                Text("Сервер HomeDrop работает на ПК и обращается к NAS по сети.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Внешний вид") {
                Picker("Тема", selection: $appearance) {
                    Text("Системная").tag("system")
                    Text("Светлая").tag("light")
                    Text("Тёмная").tag("dark")
                }
            }
            Section("Резервная копия медиатеки") {
                Toggle("Автоматическое копирование", isOn: Binding(
                    get: { backup.isEnabled },
                    set: { backup.isEnabled = $0 }
                ))
                Button("Скопировать сейчас") {
                    Task { await backup.run() }
                }
                .disabled(backup.isRunning)
                Text(backup.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("iOS выбирает время фонового запуска. Передача использует не мобильную сеть.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("О приложении") {
                LabeledContent("Приложение", value: "HomeDrop")
            }
        }
        .onAppear { address = connection.address }
    }
}
