//  SettingsView.swift
//  Pique
//
//  Settings sheet for configuring per-format appearance overrides.

import SwiftUI

struct SettingsView: View {
    private let formatGroups: [(name: String, icon: String, color: Color)] = [
        ("JSON",         "doc.text",                               .orange),
        ("YAML",         "doc.text",                               .purple),
        ("TOML",         "doc.text",                               .blue),
        ("XML",          "doc.text",                               .green),
        ("mobileconfig", "lock.doc",                               .red),
        ("AutoPkg",      "shippingbox",                            .brown),
        ("Shell",        "terminal",                               .mint),
        ("PowerShell",   "terminal",                               .blue),
        ("Python",       "chevron.left.forwardslash.chevron.right", .cyan),
        ("Ruby",         "chevron.left.forwardslash.chevron.right", .red),
        ("Go",           "chevron.left.forwardslash.chevron.right", .teal),
        ("Rust",         "chevron.left.forwardslash.chevron.right", .orange),
        ("JavaScript",   "chevron.left.forwardslash.chevron.right", .yellow),
        ("Markdown",     "doc.richtext",                           .gray),
        ("HCL",          "doc.text",                               .indigo),
    ]

    @State private var overrides: [String: AppearanceOverride] = [:]
    @State private var showLineNumbers: Bool = false
    @State private var showFinalNewline: Bool = false
    @State private var fontScale: Double = 1
    @State private var codeFontFamily: String = ""
    @State private var tableColumnLayout: TableColumnLayout = .fitContent
    private let fontScales: [Double] = [0.85, 1, 1.15, 1.3, 1.5, 2]
    private let codeFonts = ["", "SF Mono", "Menlo", "Monaco", "Courier New"]
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack {
                Text("Appearance Settings")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding()

            Divider()

            // One row per format group
            List {
                Section("General") {
                    Toggle("Show Line Numbers", isOn: $showLineNumbers)
                        .onChange(of: showLineNumbers) {
                            AppearanceSettings.showLineNumbers = showLineNumbers
                        }
                    Toggle("Show Final Newline (↵)", isOn: $showFinalNewline)
                        .onChange(of: showFinalNewline) {
                            AppearanceSettings.showFinalNewline = showFinalNewline
                        }
                    Picker("Text Size", selection: $fontScale) {
                        ForEach(fontScales, id: \.self) { scale in
                            Text("\(Int((scale * 100).rounded())) %").tag(scale)
                        }
                    }
                    .onChange(of: fontScale) {
                        AppearanceSettings.fontScale = fontScale
                    }
                    Picker("Code Font", selection: $codeFontFamily) {
                        ForEach(codeFonts, id: \.self) { family in
                            Text(family.isEmpty ? "Default" : family).tag(family)
                        }
                    }
                    .onChange(of: codeFontFamily) {
                        AppearanceSettings.codeFontFamily = codeFontFamily
                    }
                    Picker("Markdown Tables", selection: $tableColumnLayout) {
                        ForEach(TableColumnLayout.allCases, id: \.self) { layout in
                            Text(layout.label).tag(layout)
                        }
                    }
                    .onChange(of: tableColumnLayout) {
                        AppearanceSettings.tableColumnLayout = tableColumnLayout
                    }
                }

                Section("Per-Format Appearance") {
                    ForEach(formatGroups, id: \.name) { group in
                        FormatRow(
                            name: group.name,
                            icon: group.icon,
                            color: group.color,
                            override: binding(for: group.name)
                        )
                    }
                }
            }
            .listStyle(.inset)
        }
        .frame(width: 480, height: 560)
        .onAppear { loadSettings() }
    }

    private func binding(for format: String) -> Binding<AppearanceOverride> {
        Binding(
            get: { overrides[format] ?? .system },
            set: { newValue in
                overrides[format] = newValue
                AppearanceSettings.setOverride(newValue, forFormat: format)
            }
        )
    }

    private func loadSettings() {
        var loaded: [String: AppearanceOverride] = [:]
        for group in formatGroups {
            let o = AppearanceSettings.override(forFormat: group.name)
            if o != .system { loaded[group.name] = o }
        }
        overrides = loaded
        showLineNumbers = AppearanceSettings.showLineNumbers
        showFinalNewline = AppearanceSettings.showFinalNewline
        fontScale = AppearanceSettings.fontScale
        codeFontFamily = AppearanceSettings.codeFontFamily
        tableColumnLayout = AppearanceSettings.tableColumnLayout
    }
}

private struct FormatRow: View {
    let name: String
    let icon: String
    let color: Color
    @Binding var override: AppearanceOverride

    var body: some View {
        HStack {
            Label(name, systemImage: icon)
                .font(.caption.bold())
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 6))
                .foregroundStyle(color)
            Spacer()
            Picker("", selection: $override) {
                ForEach(AppearanceOverride.allCases, id: \.self) { option in
                    Text(option.label).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .fixedSize()
        }
        .padding(.vertical, 2)
    }
}

#Preview {
    SettingsView()
}
