import SwiftUI
import FolioCore

@MainActor
public struct SmartGroupSheetView: View {
    public let onSave: (SmartGroup) -> Void
    public let onCancel: () -> Void

    @State private var name: String = ""
    @State private var matchMode: SmartGroup.MatchMode = .all
    @State private var conditions: [SmartGroupCondition] = [
        SmartGroupCondition(field: "Title", op: .contains, value: "")
    ]

    private let fieldChoices = ["Any", "Title", "Author", "Year", "Journal", "Booktitle", "Keywords", "Abstract", "CiteKey", "Type", "Read"]

    public init(onSave: @escaping (SmartGroup) -> Void, onCancel: @escaping () -> Void) {
        self.onSave = onSave
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New Smart Group")
                .font(.title3.weight(.semibold))

            TextField("Group Name", text: $name)
                .textFieldStyle(.roundedBorder)

            HStack {
                Text("Match")
                Picker("Mode", selection: $matchMode) {
                    Text("all").tag(SmartGroup.MatchMode.all)
                    Text("any").tag(SmartGroup.MatchMode.any)
                }
                .labelsHidden()
                .frame(width: 80)
                Text("of the following conditions:")
            }

            VStack(spacing: 8) {
                ForEach($conditions) { $cond in
                    HStack(spacing: 8) {
                        Picker("Field", selection: $cond.field) {
                            ForEach(fieldChoices, id: \.self) { f in
                                Text(f).tag(f)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 110)

                        Picker("Operator", selection: $cond.op) {
                            Text("contains").tag(SmartGroupCondition.Operator.contains)
                            Text("does not contain").tag(SmartGroupCondition.Operator.doesNotContain)
                            Text("equals").tag(SmartGroupCondition.Operator.equals)
                            Text("≥").tag(SmartGroupCondition.Operator.greaterThanOrEqual)
                            Text("≤").tag(SmartGroupCondition.Operator.lessThanOrEqual)
                            Text("is empty").tag(SmartGroupCondition.Operator.isEmpty)
                            Text("is not empty").tag(SmartGroupCondition.Operator.isNotEmpty)
                        }
                        .labelsHidden()
                        .frame(width: 130)

                        if cond.op != .isEmpty && cond.op != .isNotEmpty {
                            TextField("Value", text: $cond.value)
                                .textFieldStyle(.roundedBorder)
                        } else {
                            Spacer()
                        }

                        Button {
                            if conditions.count > 1 {
                                conditions.removeAll { $0.id == cond.id }
                            }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.plain)
                        .disabled(conditions.count <= 1)
                    }
                }
            }

            Button {
                conditions.append(SmartGroupCondition(field: "Title", op: .contains, value: ""))
            } label: {
                Label("Add Condition", systemImage: "plus")
            }
            .controlSize(.small)

            Divider()

            HStack {
                Button("Cancel", role: .cancel) { onCancel() }
                Spacer()
                Button("Create") {
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    let group = SmartGroup(name: trimmed.isEmpty ? "Smart Group" : trimmed, matchMode: matchMode, conditions: conditions)
                    onSave(group)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
