import SwiftUI
import SwiftData
import GoogleSignIn

@Model
final class StudyTask {
    var owner: String
    var title: String
    var subject: String
    var hours: Double
    var created: Date
    var due: Date
    var googleID: String?

    init(owner: String, title: String, subject: String, hours: Double, due: Date, googleID: String?) {
        self.owner = owner
        self.title = title
        self.subject = subject
        self.hours = hours
        self.created = .now
        self.due = Calendar.current.startOfDay(for: due)
        self.googleID = googleID
    }

    func seconds(from sessions: [StudyTimelapse]) -> Int {
        let calendar = Calendar.current
        let end = calendar.dateInterval(of: .day, for: due)!.end
        return sessions.lazy.filter {
            $0.authorID == self.owner && $0.createdAt >= self.created && $0.createdAt < end
        }.flatMap(\.subjectSegments).filter {
            $0.subject.trimmingCharacters(in: .whitespacesAndNewlines).caseInsensitiveCompare(self.subject) == .orderedSame
        }.reduce(0) { $0 + max(0, $1.seconds) }
    }
}

struct StudyTasksCard: View {
    let owner: String
    let sessions: [StudyTimelapse]
    let subjects: [StudySubject]
    @Query private var tasks: [StudyTask]
    @State private var creating = false

    init(owner: String, sessions: [StudyTimelapse], subjects: [StudySubject]) {
        self.owner = owner
        self.sessions = sessions
        self.subjects = subjects
        _tasks = Query(filter: #Predicate<StudyTask> { $0.owner == owner }, sort: \StudyTask.due)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Tasks").font(PigeonTheme.headlineFont)
                Spacer()
                Button { creating = true } label: { Label("New task", systemImage: "plus") }
            }
            if tasks.isEmpty {
                Text("Set a study target for a subject and a due date.").font(PigeonTheme.captionFont)
            }
            ForEach(tasks) { task in
                let hours = Double(task.seconds(from: sessions)) / 3600
                let complete = hours >= task.hours
                Divider()
                Text(task.title).font(PigeonTheme.subheadlineFont)
                Text("\(task.subject) · \(hours.formatted(.number.precision(.fractionLength(0...2)))) / \(task.hours.formatted()) h")
                ProgressView(value: min(hours, task.hours), total: task.hours)
                Text("\(complete ? "Completed" : (task.due < Calendar.current.startOfDay(for: .now) ? "Overdue" : "Due")) · \(task.due.formatted(date: .abbreviated, time: .omitted))")
                    .font(PigeonTheme.captionFont)
            }
        }
        .padding()
        .foregroundStyle(PigeonTheme.primaryText)
        .background(PigeonTheme.cardBackground, in: RoundedRectangle(cornerRadius: 16))
        .sheet(isPresented: $creating) {
            StudyTaskEditor(owner: owner, subjects: subjects.map(\.name), imported: Set(tasks.compactMap(\.googleID)))
        }
    }
}

private struct StudyTaskEditor: View {
    let owner: String
    let subjects: [String]
    let imported: Set<String>
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var subject = ""
    @State private var hours: Double?
    @State private var due = Date.now
    @State private var googleID: String?
    @State private var choices: [GoogleStudyTask]?
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button(loading ? "Loading Google Tasks…" : "Import from Google Tasks") {
                        loading = true
                        error = nil
                        Task {
                            defer { loading = false }
                            do { choices = try await GoogleStudyTask.load().filter { !imported.contains($0.id) } }
                            catch { self.error = error.localizedDescription }
                        }
                    }.disabled(loading)
                    if let choices {
                        if choices.isEmpty { Text("No new open tasks in your default Google list.") }
                        ForEach(choices) { choice in
                            Button(choice.title) {
                                title = choice.title
                                googleID = choice.id
                                due = choice.dueDate ?? .now
                                self.choices = nil
                            }
                        }
                    }
                }
                TextField("Task title", text: $title)
                Picker("Subject", selection: $subject) {
                    ForEach(subjects, id: \.self) { Text($0).tag($0) }
                }
                TextField("Target hours", value: $hours, format: .number).keyboardType(.decimalPad)
                DatePicker("Due by", selection: $due, displayedComponents: .date)
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle("New task")
            .onAppear { if subject.isEmpty { subject = subjects.first ?? "" } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        guard let hours, owner == AuthService.shared.currentUserID else { return }
                        let task = StudyTask(owner: owner, title: title.trimmingCharacters(in: .whitespacesAndNewlines), subject: subject, hours: hours, due: due, googleID: googleID)
                        context.insert(task)
                        do { try context.save(); dismiss() }
                        catch { context.delete(task); self.error = error.localizedDescription }
                    }
                    .disabled(loading || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || subject.isEmpty || !(hours ?? 0).isFinite || (hours ?? 0) <= 0)
                }
            }
        }
    }
}

private struct GoogleStudyTask: Identifiable {
    let id: String
    let title: String
    let dueDate: Date?

    private struct Page: Decodable {
        struct Item: Decodable { let id: String; let title: String; let due: String? }
        let items: [Item]?
        let nextPageToken: String?
    }

    @MainActor static func load() async throws -> [Self] {
        let scope = "https://www.googleapis.com/auth/tasks.readonly"
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first(where: { $0.activationState == .foregroundActive }),
              var presenter = scene.keyWindow?.rootViewController else { throw URLError(.cannotLoadFromNetwork) }
        while let next = presenter.presentedViewController { presenter = next }
        let signIn = GIDSignIn.sharedInstance
        let account: GIDGoogleUser
        if let current = signIn.currentUser {
            if current.grantedScopes?.contains(scope) == true { account = current }
            else { account = try await current.addScopes([scope], presenting: presenter).user }
        } else {
            account = try await signIn.signIn(withPresenting: presenter, hint: nil, additionalScopes: [scope]).user
        }
        guard account.grantedScopes?.contains(scope) == true, let accountID = account.userID else {
            throw NSError(domain: "GoogleTasks", code: 1, userInfo: [NSLocalizedDescriptionKey: "Allow read access to Google Tasks to import a task."])
        }
        let refreshed = try await account.refreshTokensIfNeeded()
        var results: [Self] = []
        var pageToken: String?
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        repeat {
            var url = URLComponents(string: "https://tasks.googleapis.com/tasks/v1/lists/@default/tasks")!
            var query = [URLQueryItem(name: "showCompleted", value: "false"), URLQueryItem(name: "maxResults", value: "100")]
            if let pageToken { query.append(URLQueryItem(name: "pageToken", value: pageToken)) }
            url.queryItems = query
            var request = URLRequest(url: url.url!)
            request.setValue("Bearer " + refreshed.accessToken.tokenString, forHTTPHeaderField: "Authorization")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                throw NSError(domain: "GoogleTasks", code: 2, userInfo: [NSLocalizedDescriptionKey: "Google Tasks could not load your list. Check that the Tasks API is enabled and try again."])
            }
            let page = try JSONDecoder().decode(Page.self, from: data)
            for item in page.items ?? [] {
                let date = item.due.flatMap { day.date(from: String($0.prefix(10))) }
                results.append(Self(id: accountID + "/" + item.id, title: item.title, dueDate: date))
            }
            pageToken = page.nextPageToken
        } while pageToken != nil
        return results
    }
}
