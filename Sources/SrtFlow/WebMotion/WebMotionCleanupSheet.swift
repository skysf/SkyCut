import SwiftUI

// MARK: - The question before motion files are cleaned up
//
// Owns: the dialog (project menu › Clean Up Motion Files…): what goes, how much it frees, how long rendering again takes, and the box for the
// other projects beside this one (off at first; docs/plans/2026-12-13-motion-files.md, the user's decisions). Approved as a mockup 2026-12-13.
// Does not own: the numbers and the deletion (WebMotionCleanup), what shows afterwards (WebMotionFilesBar).

struct WebMotionCleanupSheet: View {
    let project: VideoEditProject
    @ObservedObject private var languageStore = AppLanguageStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var survey: WebMotionCleanup.Survey?
    @State private var problem: String?
    @State private var includesOthers = false
    /// This Mac's macOS or fonts differ from when the motions were made.
    @State private var changedSinceRendered = false

    /// `sample`: what a picture of the dialog shows (scripts/render-motion-cleanup.sh); otherwise it looks itself.
    init(project: VideoEditProject, sample: WebMotionCleanup.Survey? = nil, includesOthers: Bool = false, changed: Bool = false, problem: String? = nil) {
        self.project = project
        _changedSinceRendered = State(initialValue: changed)
        _survey = State(initialValue: sample)
        _includesOthers = State(initialValue: includesOthers)
        _problem = State(initialValue: problem)
    }

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 14) {
            Text("Clean up motion files?")
                .font(.title3.weight(.semibold))
            Text("This deletes this project’s rendered motion movies. Exported videos and the project stay as they are, and the motions themselves stay in the project.")
                .fixedSize(horizontal: false, vertical: true)
            if let problem {
                Text(verbatim: problem)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else if let survey {
                WebMotionCleanupDetails(survey: survey, changed: changedSinceRendered, includesOthers: $includesOthers)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, minHeight: 64)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                Button("Clean Up") { cleanUp() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(survey?.goes(includingOthers: includesOthers).isEmpty ?? true)
            }
        }
        .padding(20)
        .frame(width: 440)
        .onExitCommand { dismiss() }
        .task {
            guard survey == nil, problem == nil else { return }
            changedSinceRendered = project.state.allClips.contains { clip in clip.webMotion.map { !WebMotionEnvironment.warnings(for: $0).isEmpty } ?? false }
            do { survey = try await WebMotionCleanup.survey(project) } catch { problem = error.localizedDescription }
        }
    }

    /// The sheet closes at once; the bar over the preview says the rest.
    private func cleanUp() {
        guard let survey else { return }
        dismiss()
        let project = project, includesOthers = includesOthers
        Task { @MainActor in
            do {
                let outcome = try await WebMotionCleanup.clean(project, survey, includingOthers: includesOthers)
                if outcome.failed > 0 {
                    project.notice = String(format: L10n("Motion movies that could not be deleted: %lld."), Int64(outcome.failed))
                }
            } catch {
                project.notice = error.localizedDescription
            }
        }
    }
}

/// The numbers, and the box when other projects share the folder.
struct WebMotionCleanupDetails: View {
    let survey: WebMotionCleanup.Survey
    let changed: Bool
    @Binding var includesOthers: Bool

    var body: some View {
        let _ = PerfCounters.body(Self.self)
        VStack(alignment: .leading, spacing: 14) {
            if survey.goes(includingOthers: true).isEmpty {
                Text("There are no motion movies to delete in this project’s folder.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if !survey.others.isEmpty { box }
                VStack(spacing: 8) {
                    row(Text("Frees now"), WebMotionEstimate.size(survey.freed(includingOthers: includesOthers)))
                    row(renderingAgain, duration)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
            }
            if changed {
                Text("This Mac’s macOS or fonts have changed since these motions were made: rendered again, the lettering may look slightly different.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ label: Text, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            label.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 12)
            Text(verbatim: value).fontWeight(.semibold)
        }
    }

    private var both: Bool { includesOthers && !survey.others.isEmpty }

    private var renderingAgain: Text {
        guard both else { return Text("Rendering again, when you need it") }
        return survey.others.count == 1 ? Text("Rendering both projects again, when you need it")
            : Text("Rendering all these projects again, when you need it")
    }

    private var duration: String {
        let time = WebMotionEstimate.about(survey.secondsToRender(includingOthers: includesOthers))
        return both ? String(format: L10n("%@ in all"), time) : time
    }

    private var box: some View {
        Toggle(isOn: $includesOthers) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: boxTitle)
                Text(verbatim: boxDetail)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }

    private var boxTitle: String {
        survey.others.count == 1 ? String(format: L10n("Also clean up “%@”"), survey.others[0].name)
            : String(format: L10n("Also clean up the %lld other projects"), Int64(survey.others.count))
    }

    private var boxDetail: String {
        let shared = survey.others.reduce(into: Set<String>()) { $0.formUnion($1.movies) }.intersection(survey.mine).count
        if survey.others.count > 1 {
            return String(format: L10n("They are in the same folder and share motions with this one (%lld). Unless you tick this, everything they use stays."),
                          Int64(shared))
        }
        return shared == 0 ? L10n("It is in the same folder. Unless you tick this, everything it uses stays.")
            : String(format: L10n("It is in the same folder and shares motions with this one (%lld). Unless you tick this, everything it uses stays."),
                     Int64(shared))
    }
}

/// How long rendering takes and how much space it is, in round numbers.
enum WebMotionEstimate {
    static func size(_ bytes: Int64) -> String {
        guard bytes >= 1_000_000 else { return MediaFormatting.bytes(bytes) }
        let inGB = bytes >= 1_000_000_000
        return (Double(bytes) / (inGB ? 1_000_000_000 : 1_000_000)).formatted(.number.precision(.fractionLength(0...(inGB ? 1 : 0)))) + (inGB ? " GB" : " MB")
    }

    static func about(_ seconds: Double) -> String {
        seconds < 45 ? L10n("less than a minute") : String(format: L10n("about %d min"), max(1, Int((seconds / 60).rounded())))
    }
}
