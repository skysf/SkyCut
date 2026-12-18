import Darwin
import Foundation
import SrtFlowMCPKit
import SrtFlowShared
import SrtFlowWebMotionKit

// MARK: - What this Mac's WebView can draw with, as SkyCut keeps it
//
// Owns (docs/plans/2026-12-18-code-shots.md, sections 8.3–8.4): the calibration result for this macOS build, WebKit and Mac, measured
// once by the helper's calibration run (`WebMotionRenderer.calibrate`) the first time a page that names its methods renders, and kept in
// memory for the life of the app (a new macOS, WebKit or Mac is another key; nothing is written to disk); which methods it leaves for a
// page, and why a better one isn't there (the words a step-down records); the adapter identity a method's movie key carries.
// `known` only reads what is kept (get_status: no probe, no job). Does not own: the attempts (WebMotionCache), the proof (the helper).

actor WebMotionCapabilities {
    static let shared = WebMotionCapabilities()

    private var kept: (key: String, capability: WebMotionCapability)?
    private var measuring: Task<WebMotionCapability, Error>?

    /// For the checks only: answered instead of a calibration run (nil: measure).
    nonisolated(unsafe) static var forChecks: WebMotionCapability?

    /// The macOS build, WebKit and Mac the kept answer is for.
    static var systemKey: String {
        let versions = WebMotionEnvironment.versions
        return [versions.macOSBuild, versions.webKit, machine].joined(separator: "|")
    }

    static var machine: String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var model = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    /// The kept answer for this system, measured first when there is none (one calibration at a time).
    func current() async throws -> WebMotionCapability {
        if let forChecks = Self.forChecks { return forChecks }
        let key = Self.systemKey
        if let kept, kept.key == key { return kept.capability }
        if let measuring { return try await measuring.value }
        let task = Task { try await WebMotionRenderer.calibrate() }
        measuring = task
        defer { measuring = nil }
        let capability = try await task.value
        kept = (key, capability)
        return capability
    }

    /// What is kept for this system, without measuring (get_status).
    func known() -> WebMotionCapability? {
        guard let kept, kept.key == Self.systemKey else { return Self.forChecks }
        return kept.capability
    }

    /// get_status's `motion_rendering`: "unknown" until measured, else the methods this Mac has and why one isn't there.
    static func summary(_ capability: WebMotionCapability?) -> JSONValue {
        guard let capability else { return "unknown" }
        let methods = MotionMethod.allCases.filter { available(in: capability).contains($0) }.map { JSONValue.string($0.rawValue) }
        var value: [String: JSONValue] = ["methods": .array(methods)]
        if !available(in: capability).contains(.webgpu) { value["webgpu_why"] = .string(whyNot(.webgpu, in: capability)) }
        return .object(value)
    }

    /// For the checks only: forget what was measured.
    func forget() { kept = nil }

    /// The methods this Mac can draw with (2d always): WebGPU only where the secure origin is proven.
    static func available(in capability: WebMotionCapability) -> Set<MotionMethod> {
        var methods: Set<MotionMethod> = [.canvas2d]
        if capability.secureOrigin.proven && capability.webgpu.available { methods.insert(.webgpu) }
        if capability.webgl2.available { methods.insert(.webgl2) }
        return methods
    }

    /// Why `method` isn't available here, in plain English (for the record and the AI; the person sees a kind in their own words).
    static func whyNot(_ method: MotionMethod, in capability: WebMotionCapability) -> String {
        switch method {
        case .webgpu: capability.webgpu.why ?? capability.secureOrigin.why ?? "The graphics method isn't available on this Mac."
        case .webgl2: capability.webgl2.why ?? "The graphics method isn't available on this Mac."
        case .canvas2d: "The plain method failed."
        }
    }

    /// The adapter's identity a movie drawn with `method` is keyed by (nil for 2d, which draws the same on every adapter).
    static func adapter(for method: MotionMethod, in capability: WebMotionCapability) -> String? {
        switch method {
        case .webgpu: capability.webgpu.adapter
        case .webgl2: capability.webgl2.adapter
        case .canvas2d: nil
        }
    }
}
