import SwiftUI

struct SettingsView: View {
    private enum Field {
        case address, fallbackAddress, deviceName, password, currentPassword, newPassword,
            confirmPassword
    }

    @AppStorage("appearance") private var appearance = "system"
    @Environment(CloudConnection.self) private var connection
    @Environment(MediaBackup.self) private var backup
    @Environment(AppLock.self) private var appLock
    @State private var address = ""
    @State private var fallbackAddress = ""
    @State private var connecting = false
    @State private var deviceName = ""
    @State private var password = ""
    @State private var claimExisting = false
    @State private var rememberPassword = false
    @State private var passwordMessage: String?
    @State private var storage: CloudStorageInfo?
    @State private var storageError: String?
    @State private var availableFolders: [DeviceFolder] = []
    @State private var selectedFolder = ""
    @State private var folderListError: String?
    @State private var currentFolderPassword = ""
    @State private var newFolderPassword = ""
    @State private var confirmFolderPassword = ""
    @State private var savingFolderPassword = false
    @FocusState private var focusedField: Field?

    var body: some View {
        Form {
            Section("Подключение") {
                LabeledContent("NAS", value: "192.168.0.130")
                LabeledContent("HomeDrop", value: connectionStatus)
                if let server = connection.activeServer {
                    LabeledContent("Активный адрес", value: server.absoluteString)
                }
                if connection.isConnected {
                    LabeledContent("Текущее пространство", value: connection.deviceName)
                }
                TextField("Адрес сервера HomeDrop", text: $address)
                    .focused($focusedField, equals: .address)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                TextField("Запасной адрес из интернета", text: $fallbackAddress)
                    .focused($focusedField, equals: .fallbackAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Text("Вне дома домашний адрес недоступен — приложение автоматически "
                     + "попробует запасной через интернет. Пространство и пароль те же.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Подключиться") {
                    focusedField = nil
                    connection.address = address
                    connection.fallbackAddress = fallbackAddress
                    UserDefaults.standard.set(fallbackAddress, forKey: "serverFallbackAddress")
                    connecting = true
                    Task {
                        await connection.connect()
                        connecting = false
                    }
                }
                .disabled(connecting)
                if connecting {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Подключение…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                SecureField("Пароль папки, если установлен", text: $password)
                    .focused($focusedField, equals: .password)
                Toggle("Запомнить пароль на этом iPhone", isOn: $rememberPassword)
                if !availableFolders.isEmpty {
                    Picker("Моё пространство", selection: $selectedFolder) {
                        Text("Выберите пространство").tag("")
                        ForEach(availableFolders) { folder in
                            Text(folder.isLocked ? "\(folder.name) — защищено" : folder.name)
                                .tag(folder.name)
                        }
                    }
                    Text("Фотографии находятся в том пространстве, куда они были скопированы.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Войти в пространство") {
                        focusedField = nil
                        connection.address = address
                        connection.fallbackAddress = fallbackAddress
                        UserDefaults.standard.set(fallbackAddress, forKey: "serverFallbackAddress")
                        let folder = selectedFolder
                        let enteredPassword = password
                        let shouldRemember = rememberPassword
                        Task {
                            let connected = await connection.register(
                                name: folder, claimExisting: true, password: enteredPassword
                            )
                            if connected && shouldRemember && !enteredPassword.isEmpty {
                                do {
                                    try FolderPasswordStore().save(
                                        enteredPassword, address: connection.serverAddress,
                                        device: connection.deviceName
                                    )
                                    passwordMessage = "Пароль сохранён в связке ключей iPhone."
                                } catch { passwordMessage = error.localizedDescription }
                            }
                            password = ""
                        }
                    }
                    .disabled(selectedFolder.isEmpty)
                }
                Button("Обновить список пространств") {
                    connection.address = address
                    Task { await loadFolders() }
                }
                if let folderListError { Text(folderListError).font(.footnote) }
                DisclosureGroup("Создать новое пространство") {
                    TextField("Имя нового устройства", text: $deviceName)
                        .focused($focusedField, equals: .deviceName)
                    Toggle("Использовать существующую папку", isOn: $claimExisting)
                    Button("Зарегистрировать устройство") {
                        focusedField = nil
                        connection.address = address
                        connection.fallbackAddress = fallbackAddress
                        UserDefaults.standard.set(fallbackAddress, forKey: "serverFallbackAddress")
                        let shouldRemember = rememberPassword
                        Task {
                            let registered = await connection.register(
                                name: deviceName, claimExisting: claimExisting, password: password
                            )
                            if registered && shouldRemember && !password.isEmpty {
                                do {
                                    try FolderPasswordStore().save(
                                        password,
                                        address: connection.serverAddress,
                                        device: connection.deviceName
                                    )
                                    rememberPassword = true
                                    passwordMessage = "Пароль сохранён в связке ключей iPhone."
                                } catch { passwordMessage = error.localizedDescription }
                            }
                            password = ""
                        }
                    }
                    .disabled(deviceName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if address.lowercased().hasPrefix("http://") {
                    Text("При HTTP пароль и файлы передаются без шифрования в локальной сети.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Разблокировать папку") {
                    focusedField = nil
                    connection.address = address
                    connection.fallbackAddress = fallbackAddress
                    UserDefaults.standard.set(fallbackAddress, forKey: "serverFallbackAddress")
                    let shouldRemember = rememberPassword
                    Task {
                        let unlocked = await connection.unlock(password: password)
                        if unlocked && shouldRemember {
                            do {
                                try FolderPasswordStore().save(
                                    password,
                                    address: connection.serverAddress,
                                    device: connection.deviceName
                                )
                                rememberPassword = true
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
                            address: connection.serverAddress, device: connection.deviceName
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
                NavigationLink("Дополнительные папки NAS") { LinkedFoldersView() }
                    .disabled(!connection.isConnected)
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
            Section("Хранилище NAS") {
                if let storage {
                    ProgressView(
                        value: Double(storage.total - storage.free), total: Double(storage.total)
                    )
                    LabeledContent("Всего", value: fileSize(storage.total))
                    LabeledContent("Использовано", value: fileSize(storage.total - storage.free))
                    LabeledContent("Доступно", value: fileSize(storage.available))
                } else {
                    Text(storageError ?? "Информация о хранилище недоступна")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Section("Резервная копия медиатеки") {
                Toggle("Автоматическое копирование", isOn: Binding(
                    get: { backup.isEnabled },
                    set: { backup.isEnabled = $0 }
                ))
                Button("Скопировать сейчас") {
                    Task { await backup.runNow() }
                }
                .disabled(backup.isRunning)
                Text(backup.status)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if backup.requiresBackupRescan {
                    Text("Первое копирование после обновления может создать повторные копии.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("iOS выбирает время фонового запуска. Передача работает и через мобильную сеть.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Передачи") {
                NavigationLink("История передач") { TransferHistoryView() }
            }
            Section("Безопасность") {
                if connection.isConnected {
                    Text("Пространство: \(connection.deviceName)")
                    if connection.folderHasPassword {
                        SecureField("Текущий пароль пространства", text: $currentFolderPassword)
                            .focused($focusedField, equals: .currentPassword)
                    }
                    SecureField("Новый пароль пространства", text: $newFolderPassword)
                        .focused($focusedField, equals: .newPassword)
                    SecureField("Повторите новый пароль", text: $confirmFolderPassword)
                        .focused($focusedField, equals: .confirmPassword)
                    Text("От 4 до 64 символов. Пароль ограничивает доступ через HomeDrop.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(
                        connection.folderHasPassword ? "Изменить пароль" : "Защитить пространство"
                    ) {
                        focusedField = nil
                        Task { await saveFolderPassword() }
                    }
                    .disabled(savingFolderPassword || newFolderPassword.isEmpty)
                    if let passwordMessage { Text(passwordMessage).font(.footnote) }
                }
                Toggle("Блокировка приложения", isOn: Binding(
                    get: { appLock.isEnabled },
                    set: { enabled in
                        if enabled { Task { await appLock.enable() } }
                        else { appLock.disable() }
                    }
                ))
                .disabled(appLock.isAuthenticating)
                Text("Face ID, Touch ID или код устройства.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let error = appLock.error { Text(error).font(.footnote).foregroundStyle(.red) }
            }
            Section("О приложении") {
                LabeledContent("Приложение", value: "HomeDrop")
                LabeledContent(
                    "Версия", value: appVersion
                )
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .onSubmit { focusedField = nil }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Готово") { focusedField = nil }
            }
        }
        .onAppear {
            address = connection.address
            fallbackAddress = connection.fallbackAddress
            updatePasswordState()
        }
        .onChange(of: connection.deviceName) { _, _ in updatePasswordState() }
        .onChange(of: connection.serverAddress) { _, _ in updatePasswordState() }
        .onChange(of: rememberPassword) { wasRemembered, isRemembered in
            guard wasRemembered && !isRemembered && !connection.deviceName.isEmpty else { return }
            do {
                try FolderPasswordStore().remove(
                    address: connection.serverAddress, device: connection.deviceName
                )
            } catch { passwordMessage = error.localizedDescription }
        }
        .task(id: connection.isConnected) { await loadStorage() }
        .task(id: connection.serverAddress) { await loadFolders() }
    }

    private var connectionStatus: String {
        if connection.isConnected { return "Подключён" }
        if connection.needsUnlock { return "Пространство заблокировано" }
        return connection.activeServer == nil ? "Нет связи" : "Требуется вход"
    }

    private func loadFolders() async {
        do {
            let folders = try await connection.deviceFolders()
            guard !Task.isCancelled else { return }
            availableFolders = folders
            folderListError = nil
        } catch {
            guard !Task.isCancelled else { return }
            folderListError = "Не удалось загрузить список: \(error.localizedDescription)"
        }
    }

    private func saveFolderPassword() async {
        guard (4...64).contains(newFolderPassword.utf16.count) else {
            passwordMessage = "Пароль должен содержать от 4 до 64 символов."
            return
        }
        guard newFolderPassword == confirmFolderPassword else {
            passwordMessage = "Новые пароли не совпадают."
            return
        }
        savingFolderPassword = true
        defer { savingFolderPassword = false }
        do {
            let newPassword = newFolderPassword
            try await connection.setFolderPassword(newPassword, currentPassword: currentFolderPassword)
            currentFolderPassword = ""
            newFolderPassword = ""
            confirmFolderPassword = ""
            passwordMessage = "Пароль пространства установлен."
            do {
                if rememberPassword {
                    try FolderPasswordStore().save(
                        newPassword, address: connection.serverAddress,
                        device: connection.deviceName
                    )
                } else {
                    try FolderPasswordStore().remove(
                        address: connection.serverAddress, device: connection.deviceName
                    )
                }
            } catch {
                passwordMessage = "Пароль установлен, но связку ключей обновить не удалось: "
                    + error.localizedDescription
            }
            await loadFolders()
        } catch { passwordMessage = "Не удалось установить пароль: \(error.localizedDescription)" }
    }

    private func updatePasswordState() {
        guard !connection.deviceName.isEmpty else { return }
        do {
            rememberPassword = try FolderPasswordStore().load(
                address: connection.serverAddress, device: connection.deviceName
            ) != nil
        } catch { passwordMessage = error.localizedDescription }
    }

    private func loadStorage() async {
        guard connection.isConnected else { storage = nil; storageError = nil; return }
        do { storage = try await connection.storageInfo(); storageError = nil }
        catch { storage = nil; storageError = error.localizedDescription }
    }

    private func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Неизвестно"
    }
}
