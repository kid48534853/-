import SwiftUI

struct SafetyReportSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    var isEmbeddedTab: Bool = false

    @State private var selectedTemplate: ReportTemplate = .safeMoving
    @State private var customText: String = ""
    @State private var weather = WeatherInfo()
    @State private var statusText: String = ""
    @State private var sending: Bool = false
    @State private var showEmergencyConfirm = false
    @State private var showConfigSheet = false

    private var previewData: (reportId: String, text: String) {
        appState.reportService.buildMessage(
            template: selectedTemplate,
            customText: customText,
            location: appState.currentLocation,
            accuracyM: appState.currentAccuracyM,
            weather: weather
        )
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // 範本快選
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(ReportTemplate.allCases) { tpl in
                                Button(tpl.isEmergency ? "🆘 \(tpl.rawValue)" : tpl.rawValue) {
                                    selectedTemplate = tpl
                                }
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    selectedTemplate == tpl
                                        ? (tpl.isEmergency ? PeakLinkTheme.accentRed : PeakLinkTheme.accentGreen)
                                        : PeakLinkTheme.bgSurface
                                )
                                .foregroundColor(selectedTemplate == tpl ? PeakLinkTheme.bgPrimary : PeakLinkTheme.textPrimary)
                                .cornerRadius(16)
                            }
                        }
                    }

                    TextField("自訂補充文字（留空使用範本）", text: $customText)
                        .padding(10)
                        .background(PeakLinkTheme.bgSurface)
                        .cornerRadius(10)
                        .foregroundColor(PeakLinkTheme.textPrimary)

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("訊息預覽").font(.caption.bold()).foregroundColor(PeakLinkTheme.textSecondary)
                            Spacer()
                            Button("重抓天氣") { Task { await refreshWeather() } }
                                .font(.caption)
                                .foregroundColor(PeakLinkTheme.accentBlue)
                        }
                        Text(previewData.text)
                            .font(.caption)
                            .foregroundColor(PeakLinkTheme.textPrimary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                            .background(PeakLinkTheme.bgSurface)
                            .cornerRadius(10)
                    }

                    // LINE 中繼與佇列摘要
                    VStack(alignment: .leading, spacing: 6) {
                        Text("已啟用收件者：\(appState.reportConfig.activeRecipients.count) 個 · 離線待補送：\(appState.queuedReports.count) 筆")
                            .font(.caption)
                            .foregroundColor(PeakLinkTheme.textSecondary)
                        HStack {
                            Button("設定 LINE 中繼 / 收件者") { showConfigSheet = true }
                                .buttonStyle(.bordered)
                                .tint(PeakLinkTheme.accentGreen)
                                .font(.caption)
                            Button("補送佇列") {
                                Task {
                                    statusText = await appState.flushQueue()
                                }
                            }
                            .buttonStyle(.bordered)
                            .tint(PeakLinkTheme.accentOrange)
                            .font(.caption)
                        }
                    }
                    .padding(12)
                    .background(PeakLinkTheme.bgSurface)
                    .cornerRadius(12)

                    if !statusText.isEmpty {
                        Text(statusText)
                            .font(.caption.bold())
                            .foregroundColor(PeakLinkTheme.accentOrange)
                    }

                    Button {
                        if selectedTemplate.isEmergency {
                            showEmergencyConfirm = true
                        } else {
                            Task { await sendNow() }
                        }
                    } label: {
                        Text(sending ? "傳送中..." : (selectedTemplate.isEmergency ? "🆘 發送緊急求助" : "送到 LINE 機器人"))
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(selectedTemplate.isEmergency ? PeakLinkTheme.accentRed : PeakLinkTheme.accentGreen)
                            .foregroundColor(selectedTemplate.isEmergency ? .white : PeakLinkTheme.bgPrimary)
                            .cornerRadius(12)
                    }
                    .disabled(sending)
                }
                .padding(16)
            }
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("報平安")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !isEmbeddedTab {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("關閉") { dismiss() }
                    }
                }
            }
            .task { await refreshWeather() }
            .alert("確認發送緊急求助？", isPresented: $showEmergencyConfirm) {
                Button("確定發送", role: .destructive) { Task { await sendNow() } }
                Button("取消", role: .cancel) {}
            } message: {
                Text("此訊息將立即通知所有已啟用的 LINE 收件群組與家人。")
            }
            .sheet(isPresented: $showConfigSheet) {
                LineConfigEditorSheet().environmentObject(appState)
            }
        }
    }

    private func refreshWeather() async {
        guard let loc = appState.currentLocation else { return }
        weather = await appState.reportService.fetchWeather(lat: loc.lat, lon: loc.lon)
    }

    private func sendNow() async {
        sending = true
        let built = previewData
        statusText = await appState.sendReportToAll(reportId: built.reportId, isEmergency: selectedTemplate.isEmergency, text: built.text)
        sending = false
    }
}

struct LineConfigEditorSheet: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) var dismiss
    @State private var url: String = ""
    @State private var secret: String = ""
    @State private var newName: String = ""
    @State private var newTargetId: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Google Apps Script 中繼設定") {
                    TextField("中繼網址 (https://script.google.com/.../exec)", text: $url)
                        .autocapitalization(.none)
                    TextField("驗證密鑰 RELAY_SECRET", text: $secret)
                        .autocapitalization(.none)
                }
                Section("定時自動報平安（活動記錄中）") {
                    Toggle("啟用定時自動回報", isOn: $appState.reportConfig.autoReportEnabled)
                    Picker("回報間隔", selection: $appState.reportConfig.autoReportIntervalMin) {
                        Text("15 分鐘").tag(15)
                        Text("30 分鐘").tag(30)
                        Text("60 分鐘").tag(60)
                        Text("120 分鐘").tag(120)
                    }
                }
                Section("已加入的 LINE 收件者") {
                    ForEach($appState.reportConfig.recipients) { $rec in
                        Toggle(isOn: $rec.enabled) {
                            VStack(alignment: .leading) {
                                Text(rec.name)
                                Text(rec.targetId).font(.caption2).foregroundColor(PeakLinkTheme.textSecondary)
                            }
                        }
                    }
                    .onDelete { offsets in
                        appState.reportConfig.recipients.remove(atOffsets: offsets)
                    }
                }
                Section("新增收件者（群組 C... / 個人 U...）") {
                    TextField("名稱（例如：家庭群組）", text: $newName)
                    TextField("LINE groupId / userId", text: $newTargetId)
                        .autocapitalization(.none)
                    Button("加入清單") {
                        let tid = newTargetId.trimmingCharacters(in: .whitespaces)
                        guard !tid.isEmpty else { return }
                        let nm = newName.trimmingCharacters(in: .whitespaces)
                        appState.reportConfig.recipients.append(
                            LineRecipient(id: UUID().uuidString, name: nm.isEmpty ? "LINE 群組" : nm, targetId: tid, enabled: true)
                        )
                        newName = ""; newTargetId = ""
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(PeakLinkTheme.bgPrimary)
            .navigationTitle("LINE 中繼設定")
            .onAppear {
                url = appState.reportConfig.relayUrl
                secret = appState.reportConfig.relaySecret
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") {
                        var cfg = appState.reportConfig
                        cfg.relayUrl = url.trimmingCharacters(in: .whitespaces)
                        cfg.relaySecret = secret.trimmingCharacters(in: .whitespaces)
                        appState.saveReportConfig(cfg)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
