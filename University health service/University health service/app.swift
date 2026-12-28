import SwiftUI

private let navy = Color(red: 0.145, green: 0.196, blue: 0.314)

@main
struct UHSApp: App {
    @StateObject private var api = API()
    var body: some Scene {
        WindowGroup {
            Group {
                if api.userID == nil { LoginView() }
                else if api.profile == nil { JoinView() }
                else { HomeView() }
            }
            .environmentObject(api)
        }
    }
}

struct ActionButton: View {
    let title: String
    let action: () async throws -> Void
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        Button(title) {
            busy = true
            Task {
                do { try await action() } catch { message = error.localizedDescription }
                busy = false
            }
        }
        .disabled(busy)
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
    }
}

struct LoginView: View {
    @EnvironmentObject var api: API
    @State private var email = ""
    @State private var password = ""

    var body: some View {
        Form {
            Section("University Health Service") {
                TextField("Email", text: $email).textInputAutocapitalization(.never).keyboardType(.emailAddress)
                SecureField("Password", text: $password)
                ActionButton(title: "Sign in") { try await api.signIn(email: email, password: password, isNew: false) }
                ActionButton(title: "Create account") { try await api.signIn(email: email, password: password, isNew: true) }
            }
        }
    }
}

struct JoinView: View {
    @EnvironmentObject var api: API
    @State private var name = ""
    @State private var code = ""
    @State private var phone = ""

    var body: some View {
        Form {
            Section("Join the practice") {
                TextField("Full name", text: $name)
                TextField("Student or staff code", text: $code)
                TextField("Phone", text: $phone).keyboardType(.phonePad)
                ActionButton(title: "Register") {
                    let id = api.userID!
                    try await api.call("/rest/v1/profile", body: ["id": id, "full_name": name, "student_code": code, "phone": phone])
                    try await api.loadProfile(id)
                }
            }
        }
    }
}

struct Backdrop: View {
    var body: some View {
        ZStack(alignment: .bottom) {
            LinearGradient(colors: [Color(red: 0.62, green: 0.77, blue: 0.95), Color(red: 0.94, green: 0.96, blue: 0.99)],
                           startPoint: .top, endPoint: .bottom)
            if let photo = UIImage(named: "campus") {
                Image(uiImage: photo).resizable().scaledToFill().opacity(0.45)
            } else {
                Image(systemName: "building.2.fill").resizable().scaledToFit()
                    .foregroundStyle(navy.opacity(0.15)).padding(.horizontal, 20)
            }
        }
        .ignoresSafeArea()
    }
}

extension View {
    func backdrop() -> some View {
        scrollContentBackground(.hidden).background { Backdrop() }
    }
}

struct HomeView: View {
    @EnvironmentObject var api: API
    @State private var next: Item?
    @State private var alerts: [Item] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Text("University Health Service").font(.largeTitle.bold())
                        .multilineTextAlignment(.center).foregroundStyle(navy)
                    Text("Hello, \(api.profile?["full_name"] ?? "")")
                    ForEach(alerts) { a in
                        card("megaphone.fill", a["title"], a["body"])
                    }
                    card("calendar.badge.clock", "Next appointment",
                         next.map { "\(pretty($0["starts_at"])), \($0.object("doctor")["name"])" } ?? "None booked yet")
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 14)], spacing: 14) {
                        tile("Appointments", "person.text.rectangle.fill") { BookingView() }
                        tile("Opening Times", "calendar") { PagesView(title: "Opening Times", category: "hours") }
                        tile("Services", "stethoscope") { PagesView(title: "Services", category: "services") }
                        tile("Prescriptions", "envelope.open") { RecordsView(kind: "prescription") }
                        tile("Test Results", "doc.zipper") { RecordsView(kind: "test_result") }
                        tile("Health Information", "cross.case.fill") { PagesView(title: "Health Information", category: "health") }
                        tile("Contact Us", "phone.fill") { PagesView(title: "Contact Us", category: "contact") }
                        tile("My Health", "heart.text.square.fill") { HealthFormView() }
                        tile("UHS Desk", "person.badge.key.fill") { DeskView() }
                        tile("My Profile", "person.crop.circle") { ProfileView() }
                        if api.profile?["role"] == "clinician" {
                            tile("Clinic (staff)", "list.clipboard") { StaffView() }
                        }
                    }
                    Link(destination: URL(string: "tel:115")!) {
                        Label("Emergency: call 115", systemImage: "phone.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).tint(.red)
                }
                .padding()
            }
            .backdrop()
            .task { await load() }
            .refreshable { await load() }
        }
        .preferredColorScheme(.light)
    }

    private func load() async {
        let now = ISO8601DateFormatter.string(from: Date(), timeZone: .current,
                                              formatOptions: [.withFullDate, .withTime, .withColonSeparatorInTime])
        next = try? await api.rows("/rest/v1/appointment?select=starts_at,doctor(name)&status=eq.booked&patient_id=eq.\(api.userID ?? "")&starts_at=gte.\(now)&order=starts_at&limit=1").first
        alerts = (try? await api.rows("/rest/v1/page?category=eq.urgent&order=id")) ?? []
    }

    private func card(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title2).foregroundStyle(navy)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(text).font(.subheadline)
            }
            Spacer()
        }
        .padding()
        .background(.white.opacity(0.9), in: .rect(cornerRadius: 12))
    }

    private func tile(_ title: String, _ icon: String, @ViewBuilder to: @escaping () -> some View) -> some View {
        NavigationLink(destination: to) {
            VStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 38))
                Text(title).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 120)
            .foregroundStyle(.white)
            .background(navy, in: .rect(cornerRadius: 10))
        }
    }
}

struct BookingView: View {
    @EnvironmentObject var api: API
    @State private var date = Date()
    @State private var mine: [Item] = []
    @State private var free: [Item] = []
    @State private var error = ""

    var body: some View {
        List {
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            Section("My appointments") {
                if mine.isEmpty { Text("You have no appointments") }
                ForEach(mine) { a in
                    HStack {
                        Text("\(pretty(a["starts_at"]))\n\(a.object("doctor")["name"])")
                        Spacer()
                        ActionButton(title: "Cancel") {
                            try await api.call("/rest/v1/rpc/cancel", body: ["appt": a.data["id"]!])
                            await load()
                        }
                        .buttonStyle(.bordered).tint(.red)
                    }
                }
            }
            Section("Choose a date") {
                DatePicker("Date", selection: $date, in: Date()..., displayedComponents: .date)
                    .datePickerStyle(.graphical)
            }
            if free.isEmpty { Text("No free times on this day. Try another weekday.") }
            ForEach(Array(Set(free.map { $0["doctor"] })).sorted(), id: \.self) { doctor in
                Section(doctor) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 80))]) {
                        ForEach(free.filter { $0["doctor"] == doctor }) { s in
                            ActionButton(title: String(pretty(s["starts_at"]).suffix(5))) {
                                try await api.call("/rest/v1/rpc/book", body: ["doc": s.data["doctor_id"]!, "at_time": s["starts_at"]])
                                await load()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
        .backdrop()
        .navigationTitle("Appointments")
        .task(id: date) { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        do {
            mine = try await api.rows("/rest/v1/appointment?select=id,starts_at,doctor(name)&status=eq.booked&patient_id=eq.\(api.userID ?? "")&order=starts_at")
            free = try await api.rows("/rest/v1/rpc/free_slots", body: ["d": f.string(from: date)])
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

private func pretty(_ s: String) -> String {
    String(s.prefix(16)).replacingOccurrences(of: "T", with: " ")
}

struct RecordsView: View {
    @EnvironmentObject var api: API
    let kind: String
    @State private var visits: [Item] = []
    @State private var status = "Loading..."

    var body: some View {
        List {
            if !status.isEmpty { Text(status) }
            ForEach(visits) { v in
                Section("\(v["visit_date"]): \(v["diagnosis"])") {
                    ForEach(v.list(kind)) { r in
                        VStack(alignment: .leading) {
                            Text(kind == "prescription" ? r["medicine"] : r["name"]).font(.headline)
                            Text(kind == "prescription" ? r["dosage"] : r["result"])
                        }
                    }
                }
            }
        }
        .backdrop()
        .navigationTitle(kind == "prescription" ? "Prescriptions" : "Test Results")
        .task {
            do {
                visits = try await api.rows("/rest/v1/visit?select=*,\(kind)(*)&patient_id=eq.\(api.userID ?? "")&order=visit_date.desc")
                    .filter { !$0.list(kind).isEmpty }
                status = visits.isEmpty ? "Nothing yet. Records appear after a clinician saves your visit." : ""
            } catch { status = error.localizedDescription }
        }
    }
}

struct PagesView: View {
    @EnvironmentObject var api: API
    let title: String
    let category: String
    @State private var pages: [Item] = []
    @State private var status = "Loading..."

    var body: some View {
        List {
            if !status.isEmpty { Text(status) }
            ForEach(pages) { p in
                Section(p["title"]) { Text(p["body"]) }
            }
        }
        .backdrop()
        .navigationTitle(title)
        .task {
            do {
                pages = try await api.rows("/rest/v1/page?category=eq.\(category)&order=id")
                status = pages.isEmpty ? "No content yet" : ""
            } catch { status = error.localizedDescription }
        }
    }
}

struct ProfileView: View {
    @EnvironmentObject var api: API

    var body: some View {
        List {
            LabeledContent("Name", value: api.profile?["full_name"] ?? "")
            LabeledContent("Code", value: api.profile?["student_code"] ?? "")
            LabeledContent("Phone", value: api.profile?["phone"] ?? "")
            LabeledContent("Role", value: api.profile?["role"] ?? "")
            Button("Sign out", role: .destructive) { api.signOut() }
        }
        .backdrop()
        .navigationTitle("My Profile")
    }
}

struct StaffView: View {
    @EnvironmentObject var api: API
    @State private var open: [Item] = []

    var body: some View {
        List(open) { a in
            NavigationLink("\(pretty(a["starts_at"])), \(a.object("profile")["full_name"])") {
                VisitForm(appointment: a)
            }
        }
        .navigationTitle("Open appointments")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        open = (try? await api.rows("/rest/v1/appointment?select=id,starts_at,patient_id,profile(full_name)&status=eq.booked&order=starts_at")) ?? []
    }
}

struct VisitForm: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let appointment: Item
    @State private var f = Array(repeating: "", count: 5)
    private let labels = ["Diagnosis", "Medicine", "Dosage", "Test name", "Test result"]

    @State private var health: Item?

    var body: some View {
        Form {
            Section("Patient's health information (self-reported)") {
                ForEach(0..<6, id: \.self) { i in
                    LabeledContent(healthFields[i].label, value: health?[healthFields[i].key] ?? "")
                }
            }
            ForEach(0..<5, id: \.self) { i in TextField(labels[i], text: $f[i]) }
            ActionButton(title: "Save visit") {
                try await api.call("/rest/v1/rpc/record_visit", body: [
                    "appt": appointment.data["id"]!, "diagnosis": f[0], "medicine": f[1],
                    "dosage": f[2], "test": f[3], "result": f[4]])
                dismiss()
            }
            .disabled(f[0].isEmpty)
        }
        .task { health = try? await api.rows("/rest/v1/health_info?patient_id=eq.\(appointment["patient_id"])").first }
    }
}

private let healthFields: [(key: String, label: String)] = [
    ("blood_type", "Blood type"), ("height", "Height (cm)"), ("weight", "Weight (kg)"),
    ("allergies", "Allergies"), ("conditions", "Long-term conditions"), ("medicines", "Current medicines")
]

struct HealthFormView: View {
    @EnvironmentObject var api: API
    @State private var values = Array(repeating: "", count: 6)
    @State private var status = "Loading..."
    @State private var loaded = false

    var body: some View {
        Form {
            ForEach(0..<6, id: \.self) { i in
                Section(healthFields[i].label) {
                    TextField("Leave empty if none or unknown", text: $values[i], axis: .vertical)
                }
            }
            ActionButton(title: "Save") {
                let v = values
                try await api.call("/rest/v1/rpc/save_health", body: [
                    "blood": v[0], "h": v[1], "w": v[2], "allergy": v[3], "cond": v[4], "meds": v[5]])
                status = "Saved"
            }
            .disabled(!loaded)
            Text(status)
        }
        .backdrop()
        .navigationTitle("My Health")
        .task {
            do {
                let row = try await api.rows("/rest/v1/health_info?patient_id=eq.\(api.userID ?? "")").first
                if let row { values = healthFields.map { row[$0.key] } }
                loaded = true
                status = "Only you and clinic staff can see this."
            } catch { status = error.localizedDescription }
        }
    }
}
