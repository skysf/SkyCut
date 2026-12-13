import Foundation

// MARK: - 工具清单：一份，两边用
//
// 管什么：SrtFlow 给 AI 的每一个工具叫什么、干什么、收什么参数（JSON Schema）。
// 小程序回 `tools/list` 读它，App 分派 `tools/call` 也按 `MCPToolName` 走 —— 两边的
// switch 都是穷举的，**加一个工具漏了哪一边，编译器当场报错**，不需要另写守卫。
// 不管什么：工具真正怎么做（App 里的 AI*Tools.swift）。
//
// 说明文字用英文写（模型读英文最准）；AI 回用户时用用户的语言。每条说明写清三件事：
// 做什么、不传的参数怎么办、什么时候会反过来问用户（needs_confirmation）。
// 各组工具的文字在 MCPProjectTools / MCPTimelineTools / MCPSenseTools / MCPMediaTools / MCPFileTools /
// MCPSubtitleExportTools / MCPEncodeTools / MCPSmartEditTools / MCPRecipeTools / MCPCraftCardsTool / MCPScreenTools 里；
// 说明书工具 skycut_guide 的名片在 MCPGuideTool，说明书的内容在 MCPGuide / MCPGuideTopics。

/// 全部工具的名字。**顺序就是 `tools/list` 的顺序**（2026-07-28 版协议要求清单顺序稳定）。
public enum MCPToolName: String, CaseIterable, Sendable {
    /// 说明书排第一个：按清单顺序展示的客户端最先看到它（docs/architecture/mcp-guide.md）。
    case skycutGuide = "skycut_guide"
    case getStatus = "get_status"
    case setView = "set_view"
    case openFolder = "open_folder"
    case readDocument = "read_document"
    case recipes = "recipes"
    case saveRecipe = "save_recipe"
    case craftCards = "craft_cards"
    case manageFiles = "manage_files"
    case openProject = "open_project"
    case newProject = "new_project"
    case closeProject = "close_project"
    case saveProject = "save_project"
    case getTimeline = "get_timeline"
    case look = "look"
    case listen = "listen"
    case inspectVideo = "inspect_video"
    case transcribe = "transcribe"
    case findAudio = "find_audio"
    case addVoiceover = "add_voiceover"
    case syncVoiceover = "sync_voiceover"
    case listVoices = "list_voices"
    case manageVoices = "manage_voices"
    case changeVoice = "change_voice"
    case recordScreen = "record_screen"
    case generateMedia = "generate_media"
    case listCharacters = "list_characters"
    case getCharacter = "get_character"
    case manageCharacters = "manage_characters"
    case upscaleClip = "upscale_clip"
    case addClips = "add_clips"
    case editClip = "edit_clip"
    case editClips = "edit_clips"
    case setKeyframes = "set_keyframes"
    case setTrack = "set_track"
    case splitClip = "split_clip"
    case freezeFrame = "freeze_frame"
    case cutSpeech = "cut_speech"
    case cutToBeat = "cut_to_beat"
    case deleteItems = "delete_items"
    case duplicateItems = "duplicate_items"
    case setTransition = "set_transition"
    case setText = "set_text"
    case setMotion = "set_motion"
    case setTexts = "set_texts"
    case setShape = "set_shape"
    case setShapes = "set_shapes"
    case setFilter = "set_filter"
    case setCanvas = "set_canvas"
    case generateSubtitles = "generate_subtitles"
    case translateSubtitles = "translate_subtitles"
    case getSubtitles = "get_subtitles"
    case editSubtitles = "edit_subtitles"
    case exportVideo = "export_video"
    case exportSubtitles = "export_subtitles"
    case compressVideos = "compress_videos"
    case burnSubtitles = "burn_subtitles"
    case convertSubtitles = "convert_subtitles"
    case getJob = "get_job"
    case cancelJob = "cancel_job"
    case undo = "undo"
    case seek = "seek"
    case getSettings = "get_settings"
    case setSettings = "set_settings"

    /// 工具的说明书：各组写的那一份，碰工程的再统一加上可选的 `project` 参数（只写在这一处，说明只有一句）。
    public var definition: MCPToolDefinition {
        var definition = groupDefinition
        if takesProject { definition.addProjectParameter() }
        return definition
    }

    /// 收不收 `project`（p1、p2…，指定作用在这个会话的哪个工程上；docs/plans/2026-10-17-multi-project-ai-editing.md 板 1）：
    /// 改 / 读工程内容的、默认值跟着工程走的都收。只碰文件、设置、任务的不收；open_project / new_project 是开工程的，回 id、不收。
    public var takesProject: Bool {
        switch self {
        case .skycutGuide, .getStatus, .getSettings, .setSettings, .listCharacters, .getCharacter, .manageCharacters, .openFolder, .readDocument, .saveRecipe, .openProject, .newProject, .findAudio,
             .compressVideos, .burnSubtitles, .convertSubtitles, .getJob, .cancelJob, .listVoices, .manageVoices, .craftCards:
            return false
        // set_view：带 project 只改那一个，不带改这个会话的默认（方案 F 节）。recipes: whose film's editing style (SS5 plan 5.5).
        // manage_files: for clean_motion, its only action about a project.
        case .setView, .recipes, .manageFiles, .generateMedia, .closeProject, .saveProject, .getTimeline, .look, .listen, .inspectVideo, .transcribe, .addVoiceover, .recordScreen,
             .changeVoice,
             .upscaleClip, .addClips, .editClip, .editClips, .syncVoiceover, .setKeyframes, .setTrack, .splitClip, .freezeFrame, .cutSpeech, .cutToBeat,
             .deleteItems, .duplicateItems, .setTransition, .setText, .setMotion, .setTexts, .setShape, .setShapes, .setFilter, .setCanvas, .generateSubtitles,
             .translateSubtitles, .getSubtitles, .editSubtitles, .exportVideo, .exportSubtitles, .undo, .seek:
            return true
        }
    }

    private var groupDefinition: MCPToolDefinition {
        switch self {
        case .skycutGuide: return MCPGuideTool.definition
        case .listCharacters, .getCharacter, .manageCharacters: return MCPCharacterTools.definition(for: self)
        case .listVoices, .manageVoices: return MCPVoiceLibraryTools.definition(for: self)
        case .changeVoice: return MCPVoiceChangeTool.definition
        case .setMotion: return MCPMotionTool.definition
        case .inspectVideo: return MCPInspectionTool.definition
        case .syncVoiceover: return MCPVoiceoverSyncTool.definition
        case .getSettings, .setSettings:
            return MCPSettingsTools.definition(for: self)
        case .editClips, .setTexts, .setShapes:
            return MCPBatchTools.definition(for: self)
        case .getStatus, .setView, .openFolder, .openProject, .newProject, .closeProject, .saveProject, .undo, .seek:
            return MCPProjectTools.definition(for: self)
        case .getTimeline, .addClips, .editClip, .setKeyframes, .setTrack, .splitClip, .freezeFrame, .deleteItems,
             .duplicateItems,
             .setTransition,
             .setText, .setShape, .setFilter, .setCanvas:
            return MCPTimelineTools.definition(for: self)
        case .look, .listen:
            return MCPSenseTools.definition(for: self)
        case .findAudio, .addVoiceover:
            return MCPMediaTools.definition(for: self)
        case .recordScreen:
            return MCPScreenTools.definition(for: self)
        case .generateMedia, .upscaleClip:
            return MCPGenerationTools.definition(for: self)
        case .recipes, .saveRecipe:
            return MCPRecipeTools.definition(for: self)
        case .craftCards: return MCPCraftCardsTool.definition
        case .transcribe, .cutSpeech, .cutToBeat:
            return MCPSmartEditTools.definition(for: self)
        case .compressVideos, .burnSubtitles, .convertSubtitles:
            return MCPEncodeTools.definition(for: self)
        case .readDocument, .manageFiles:
            return MCPFileTools.definition(for: self)
        case .generateSubtitles, .translateSubtitles, .getSubtitles, .editSubtitles,
             .exportVideo, .exportSubtitles, .getJob, .cancelJob:
            return MCPSubtitleExportTools.definition(for: self)
        }
    }

    /// 工具使用哪个云端提供方（不是发现权限）。Key、套餐、积分在 App 执行时核对。
    public var provider: MCPProvider? {
        switch self {
        // 2026-10-28 起两个都走 Sky Studio、花积分（收费方案第 6 刀）；云端配音也走 Sky Studio（add_voiceover 一直列着）。
        case .generateMedia, .upscaleClip, .listCharacters, .getCharacter, .manageCharacters, .listVoices, .manageVoices, .changeVoice: return .skystudio
        default: return nil
        }
    }

    /// 始终列全。保留 providers 参数兼容旧调用方；客户端可能只在会话开始时加载一次清单。
    public static func listed(providers: Set<MCPProvider>) -> [MCPToolName] {
        allCases
    }

    /// `tools/list` 的 `tools` 数组（配了这些提供方时）。
    public static func listJSON(providers: Set<MCPProvider>) -> JSONValue {
        .array(listed(providers: providers).map(\.definition.json))
    }

    /// 全部工具（每个提供方都配好的样子）：自检和说明总长度的守卫看的是这一份，不是某个用户此刻看到的。
    public static var listJSON: JSONValue { listJSON(providers: Set(MCPProvider.allCases)) }
}

/// 一个工具的说明书。
public struct MCPToolDefinition: Sendable {
    public var name: MCPToolName
    public var title: String
    public var description: String
    public var inputSchema: JSONValue
    /// 只读：不改工程、不写文件（客户端据此决定要不要每次都问用户）。
    public var readOnly: Bool
    /// 会删掉东西（时间线上的、撤销掉的、进废纸篓的文件；删文件时 SrtFlow 自己还会走 needs_confirmation）。
    /// SrtFlow 从不覆盖文件（撞名加编号），所以只是「写新文件」的工具不算。
    public var destructive: Bool
    /// 会连到外面的服务、花用户的钱（云端媒体：Sky Studio）。其余工具都在这台 Mac 上做。
    public var openWorld: Bool
    /// 清单条目上的 `_meta`（给客户端看的提示，不进模型）。现在只有说明书带 `anthropic/alwaysLoad`：
    /// Claude Code 把它预先加载、不用先搜（docs/architecture/mcp-guide.md）。没有就不写这个键。
    public var meta: JSONValue?

    public init(
        _ name: MCPToolName, title: String, description: String,
        input: JSONValue = MCPSchema.object([:]), readOnly: Bool = false, destructive: Bool = false, openWorld: Bool = false,
        meta: JSONValue? = nil
    ) {
        self.name = name
        self.title = title
        self.description = description
        self.inputSchema = input
        self.readOnly = readOnly
        self.destructive = destructive
        self.openWorld = openWorld
        self.meta = meta
    }

    /// 加上可选的 `project` 参数（`MCPToolName.takesProject` 的那些）。说明全清单只有这一句。
    mutating func addProjectParameter() {
        guard case .object(var schema) = inputSchema, case .object(var properties)? = schema["properties"] else { return }
        properties["project"] = MCPSchema.string(MCPProjectTools.projectParameter)
        schema["properties"] = .object(properties)
        inputSchema = .object(schema)
    }

    public var json: JSONValue {
        var entry: [String: JSONValue] = [
            "name": .string(name.rawValue),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
            "annotations": [
                "title": .string(title),
                "readOnlyHint": .bool(readOnly),
                "destructiveHint": .bool(destructive),
                "idempotentHint": .bool(readOnly),
                // 全在这台 Mac 上做；上网的只有 SrtFlow 自己的音乐库（一份固定的清单，不是开放的网络）
                // 和云端媒体工具（Sky Studio：用户的账号与积分）。
                "openWorldHint": .bool(openWorld)
            ]
        ]
        if let meta { entry["_meta"] = meta }
        return .object(entry)
    }
}

/// 写 JSON Schema 的几个小积木。只放清单里真用到的几种。
public enum MCPSchema {
    public static func object(
        _ properties: [String: JSONValue], required: [String] = [], description: String? = nil
    ) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "object", "properties": .object(properties)]
        if !required.isEmpty { schema["required"] = .array(required.map { .string($0) }) }
        if let description { schema["description"] = .string(description) }
        return .object(schema)
    }

    public static func string(_ description: String, oneOf values: [String]? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "string", "description": .string(description)]
        if let values { schema["enum"] = .array(values.map { .string($0) }) }
        return .object(schema)
    }

    public static func number(_ description: String, minimum: Double? = nil, maximum: Double? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "number", "description": .string(description)]
        if let minimum { schema["minimum"] = .number(minimum) }
        if let maximum { schema["maximum"] = .number(maximum) }
        return .object(schema)
    }

    public static func integer(_ description: String, minimum: Int? = nil, maximum: Int? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "integer", "description": .string(description)]
        if let minimum { schema["minimum"] = .number(Double(minimum)) }
        if let maximum { schema["maximum"] = .number(Double(maximum)) }
        return .object(schema)
    }

    public static func boolean(_ description: String) -> JSONValue {
        ["type": "boolean", "description": .string(description)]
    }

    public static func array(of items: JSONValue, _ description: String, minItems: Int? = nil, maxItems: Int? = nil) -> JSONValue {
        var schema: [String: JSONValue] = ["type": "array", "items": items, "description": .string(description)]
        if let minItems { schema["minItems"] = .number(Double(minItems)) }
        if let maxItems { schema["maxItems"] = .number(Double(maxItems)) }
        return .object(schema)
    }

    /// 几个工具都收的「确认令牌」：只有用户在对话里点头之后，才把上一次结果里给的那个令牌带回来。
    public static let confirmToken = string("Returned token after approval.")

    /// 轨道名：V1 是主视频轨，V2、V3… 是叠在上面的视频轨，A1、A2… 是音频轨。
    public static let trackDescription =
        "V1 main; V2+ video; A1+ audio; new_video/new_audio create tracks."
}
