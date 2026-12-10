import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = "system"
    @Environment(CloudConnection.self) private var connection
    @State private var address = ""
    @State private var deviceName = ""

    var body: some View {
        Form {
            Section("Подключение") {
                LabeledContent("NAS", value: "192.168.0.130")
                LabeledContent("HomeDrop", value: connection.isConnected ? "Подключён" : "Нет связи")
                TextField("Адрес сервера HomeDrop", text: $address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Подключиться") {
                    connection.address = address
                    Task { await connection.connect() }
                }
                TextField("Имя нового устройства", text: $deviceName)
                Button("Зарегистрировать устройство") {
                    connection.address = address
                    Task { await connection.register(name: deviceName) }
                }
                .disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
