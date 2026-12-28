import SwiftUI

private func day(_ d: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: d)
}

struct DeskView: View {
    @EnvironmentObject var api: API
    @State private var role = ""
    @State private var patients: [Item] = []
    @State private var search = ""
    @State private var error = ""

    var body: some View {
        List {
            if !error.isEmpty { Text(error) }
            if role == "reception" {
                NavigationLink("Register a patient") { RegisterPatientView() }
            }
            ForEach(patients.filter { search.isEmpty || "\($0["full_name"]) \(code($0))".localizedCaseInsensitiveContains(search) }) { p in
                NavigationLink {
                    if role == "reception" { WeekView(patient: p) } else { ChartView(patient: p) }
                } label: {
                    VStack(alignment: .leading) {
                        Text(p["full_name"]).font(.headline)
                        Text("\(code(p)), born \(p["date_of_birth"]), phone \(p["phone_number"])").font(.caption)
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Name or code")
        .navigationTitle(role.isEmpty ? "UHS Desk" : role.capitalized)
        .task { await load() }
        .refreshable { await load() }
    }

    private func code(_ p: Item) -> String {
        p.object("student")["student_code"] + p.object("staff")["uni_staff_code"]
    }

    private func load() async {
        do {
            role = try await api.rows("/rest/v1/app_user?user_id=eq.\(api.userID ?? "")", uhs: true).first?["role"] ?? ""
            guard role == "reception" || role == "clinician" else {
                error = "This account is not a reception or clinician account."
                return
            }
            patients = try await api.rows("/rest/v1/patient?select=*,student(student_code),staff(uni_staff_code)&order=full_name", uhs: true)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct RegisterPatientView: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    @State private var isStudent = true
    @State private var dob = Date()
    @State private var f = Array(repeating: "", count: 6)
    private let labels = ["Full name", "Gender", "Phone", "Student or staff code", "Faculty", "Office (staff only)"]

    var body: some View {
        Form {
            Picker("Type", selection: $isStudent) {
                Text("Student").tag(true)
                Text("Staff").tag(false)
            }
            .pickerStyle(.segmented)
            DatePicker("Date of birth", selection: $dob, in: ...Date(), displayedComponents: .date)
            ForEach(0..<6, id: \.self) { i in TextField(labels[i], text: $f[i]) }
            ActionButton(title: "Register") {
                try await api.call("/rest/v1/rpc/register_patient", body: [
                    "name": f[0], "gender": f[1], "phone": f[2], "code": f[3], "faculty": f[4], "office": f[5],
                    "dob": day(dob), "is_student": isStudent], uhs: true)
                dismiss()
            }
            .disabled(f[0].isEmpty || f[3].isEmpty)
        }
        .navigationTitle("New patient")
    }
}

struct WeekView: View {
    @EnvironmentObject var api: API
    let patient: Item
    @State private var week = Date()
    @State private var slots: [Item] = []
    @State private var status = ""

    var body: some View {
        List {
            DatePicker("Week of", selection: $week, displayedComponents: .date)
            Text(status.isEmpty ? "\(slots.count) free slots" : status)
            ForEach(slots) { s in
                ActionButton(title: "\(s["starts_at"].prefix(16).replacingOccurrences(of: "T", with: " ")), \(s["doctor"])") {
                    try await api.call("/rest/v1/rpc/book", body: [
                        "pid": patient.data["patient_id"]!, "med": s.data["med_staff_id"]!, "at_time": s["starts_at"]], uhs: true)
                    await load()
                    status = "Booked"
                }
            }
        }
        .navigationTitle(patient["full_name"])
        .task(id: week) { await load() }
    }

    private func load() async {
        do {
            slots = try await api.rows("/rest/v1/rpc/free_slots", body: ["week": day(week)], uhs: true)
            status = ""
        } catch { status = error.localizedDescription }
    }
}

struct ChartView: View {
    @EnvironmentObject var api: API
    let patient: Item
    @State private var visits: [Item] = []
    @State private var allergies: [Item] = []
    @State private var doses: [Item] = []
    @State private var courses: [Item] = []
    @State private var allergen = ""
    @State private var severity = "mild"
    @State private var error = ""

    private var pid: String { patient["patient_id"] }

    var body: some View {
        List {
            if !error.isEmpty { Text(error).foregroundStyle(.red) }
            NavigationLink("New consultation") { ConsultView(patient: patient) }
            Section("Allergies") {
                ForEach(allergies) { Text("\($0.object("allergy")["allergen_name"]) (\($0["severity"]))") }
                TextField("New allergen", text: $allergen)
                Picker("Severity", selection: $severity) {
                    ForEach(["mild", "moderate", "severe"], id: \.self) { Text($0) }
                }
                ActionButton(title: "Add allergy") {
                    try await api.call("/rest/v1/rpc/add_allergy", body: [
                        "pid": patient.data["patient_id"]!, "name": allergen, "severity": severity, "note": ""], uhs: true)
                    allergen = ""
                    await load()
                }
                .disabled(allergen.isEmpty)
            }
            Section("Vaccinations") {
                ForEach(courses) { c in
                    let given = doses.filter { $0["course_id"] == c["course_id"] }.count
                    HStack {
                        Text("\(c["course_name"]): \(given)/\(c["required_doses"])")
                        Spacer()
                        ActionButton(title: "Record dose") {
                            try await api.call("/rest/v1/rpc/add_dose", body: [
                                "pid": patient.data["patient_id"]!, "course": c.data["course_id"]!], uhs: true)
                            await load()
                        }
                        .buttonStyle(.bordered)
                        .disabled(given >= Int(c["required_doses"]) ?? 0)
                    }
                }
            }
            ForEach(visits) { v in
                Section("\(v["consultation_date"].prefix(10)): \(v["diagnosis"])") {
                    Text("Symptoms: \(v["symptoms"])")
                    ForEach(v.object("prescription").list("prescription_line")) { l in
                        Text("\(l.object("medicine")["medicine_name"]), \(l["dosage"]), \(l["frequency"]), \(l["duration_days"]) days")
                    }
                }
            }
        }
        .navigationTitle(patient["full_name"])
        .task { await load() }
    }

    private func load() async {
        do {
            visits = try await api.rows("/rest/v1/consultation?select=*,prescription(prescription_line(*,medicine(medicine_name)))&patient_id=eq.\(pid)&order=consultation_date.desc", uhs: true)
            allergies = try await api.rows("/rest/v1/patient_allergy?select=severity,allergy(allergen_name)&patient_id=eq.\(pid)", uhs: true)
            doses = try await api.rows("/rest/v1/vaccination_record?patient_id=eq.\(pid)", uhs: true)
            courses = try await api.rows("/rest/v1/vaccination_course", uhs: true)
            error = ""
        } catch { self.error = error.localizedDescription }
    }
}

struct ConsultView: View {
    @EnvironmentObject var api: API
    @Environment(\.dismiss) private var dismiss
    let patient: Item
    @State private var doctors: [Item] = []
    @State private var medicines: [Item] = []
    @State private var appointments: [Item] = []
    @State private var doctor = 0
    @State private var appointment = 0
    @State private var medicine = 0
    @State private var f = Array(repeating: "", count: 7)
    @State private var lines: [[String: Any]] = []
    private let labels = ["Symptoms", "Diagnosis", "Notes", "Dose", "Frequency", "Days", "Quantity"]

    var body: some View {
        Form {
            Picker("Doctor", selection: $doctor) {
                Text("Choose").tag(0)
                ForEach(doctors) { Text($0["full_name"]).tag(Int($0["med_staff_id"]) ?? 0) }
            }
            Picker("Appointment", selection: $appointment) {
                Text("Walk-in").tag(0)
                ForEach(appointments) {
                    Text(String($0["appointment_time"].prefix(16))).tag(Int($0["appointment_id"]) ?? 0)
                }
            }
            ForEach(0..<3, id: \.self) { i in TextField(labels[i], text: $f[i], axis: .vertical) }
            Section("Prescription: \(lines.count) lines added") {
                Picker("Medicine", selection: $medicine) {
                    Text("Choose").tag(0)
                    ForEach(medicines) {
                        Text("\($0["medicine_name"]) (stock \($0["stock_quantity"]))").tag(Int($0["medicine_id"]) ?? 0)
                    }
                }
                ForEach(3..<7, id: \.self) { i in TextField(labels[i], text: $f[i]) }
                Button("Add line") {
                    lines.append(["medicine_id": medicine, "dosage": f[3], "frequency": f[4],
                                  "days": Int(f[5])!, "quantity": Int(f[6])!])
                    medicine = 0
                    for i in 3..<7 { f[i] = "" }
                }
                .disabled(medicine == 0 || (Int(f[5]) ?? 0) <= 0 || (Int(f[6]) ?? 0) <= 0)
            }
            ActionButton(title: "Save consultation") {
                try await api.call("/rest/v1/rpc/save_consultation", body: [
                    "pid": patient.data["patient_id"]!, "med": doctor,
                    "appt": appointment == 0 ? NSNull() : appointment as Any,
                    "symptoms": f[0], "diagnosis": f[1], "notes": f[2], "lines": lines], uhs: true)
                dismiss()
            }
            .disabled(doctor == 0 || f[1].isEmpty)
        }
        .navigationTitle("Consultation")
        .task {
            doctors = (try? await api.rows("/rest/v1/medical_staff", uhs: true)) ?? []
            medicines = (try? await api.rows("/rest/v1/medicine", uhs: true)) ?? []
            appointments = (try? await api.rows("/rest/v1/appointment?patient_id=eq.\(patient["patient_id"])&status=eq.scheduled", uhs: true)) ?? []
        }
    }
}//
//  staff.swift
//  University health service
//
//  Created by MAY 05 on 28/12/26.
//

