import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = "system"
    @Environment(CloudConnection.self) private var connection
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
            Section("О приложении") {
                LabeledContent("Режим", value: "Демонстрация")
            }
        }
        .onAppear { address = connection.address }
    }
}
