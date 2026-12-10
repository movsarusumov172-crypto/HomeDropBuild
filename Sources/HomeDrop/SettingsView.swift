import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = "system"
    @Environment(CloudConnection.self) private var connection
    @Environment(MediaBackup.self) private var backup
    @State private var address = ""
    @State private var deviceName = ""
    @State private var password = ""
    @State private var claimExisting = false
    @State private var rememberPassword = false
    @State private var passwordMessage: String?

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
                Toggle("Запомнить пароль для резервного копирования", isOn: $rememberPassword)
                if address.lowercased().hasPrefix("http://") {
                    Text("При HTTP пароль и файлы передаются без шифрования в локальной сети.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Зарегистрировать устройство") {
                    connection.address = address
                    Task {
                        let registered = await connection.register(
                            name: deviceName, claimExisting: claimExisting, password: password
                        )
                        if registered && rememberPassword && !password.isEmpty {
                            do {
                                try FolderPasswordStore().save(
                                    password,
                                    address: connection.address,
                                    device: connection.deviceName
                                )
                                passwordMessage = "Пароль сохранён в связке ключей iPhone."
                            } catch { passwordMessage = error.localizedDescription }
                        }
                        password = ""
                    }
                }
                .disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Button("Разблокировать папку") {
                    connection.address = address
                    Task {
                        let unlocked = await connection.unlock(password: password)
                        if unlocked && rememberPassword {
                            do {
                                try FolderPasswordStore().save(
                                    password,
                                    address: connection.address,
                                    device: connection.deviceName
                                )
                                passwordMessage = "Пароль сохранён в связке ключей iPhone."
                            } catch { passwordMessage = error.localizedDescription }
                        }
                        password = ""
                    }
                }
                .disabled(password.isEmpty)
                Button("Забыть сохранённый пароль") {
                    do {
                        try FolderPasswordStore().remove(
                            address: connection.address, device: connection.deviceName
                        )
                        rememberPassword = false
                        passwordMessage = "Пароль удалён из связки ключей."
                    } catch { passwordMessage = error.localizedDescription }
                }
                .disabled(connection.deviceName.isEmpty)
                if let passwordMessage { Text(passwordMessage).font(.footnote) }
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
