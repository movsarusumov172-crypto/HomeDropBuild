import SwiftUI

struct SettingsView: View {
    @AppStorage("appearance") private var appearance = "system"

    var body: some View {
        Form {
            Section("Подключение") {
                LabeledContent("NAS", value: "Не подключён")
                Text("Настройка подключения появится после выбора способа интеграции.")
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
    }
}
