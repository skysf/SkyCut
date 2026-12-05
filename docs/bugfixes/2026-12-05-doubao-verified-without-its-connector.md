# 2026-12-05 Doubao showed "Verified this session" without its connector

## Symptom

On 2026-12-04 the user copied Connect AI's "Copy to AI chat" text for Doubao Desktop and pasted it into a Doubao 工作 task
(本地电脑). Doubao has no action for adding a connector, so its agent started
`/Applications/SkyCut.app/Contents/Helpers/skycut-mcp` itself over stdio and called `get_status` (it read "Untitled", p1).
While probing it ended a Codex-started `skycut-mcp`, and it told the user that SkyCut's Settings has a Connect button that
writes Doubao's configuration (there is none). SkyCut then reported Doubao Desktop as verified (`get_settings section=ai`
at 00:1x on 12-05: `doubao` = `verified_this_session`) although Doubao had no connector. Pasted into a 对话 (chat), the
same text made Doubao search the web and answer with steps for other apps: a 对话 has no local computer and no connectors.

## Root cause

1. **A name verified the tile.** A successful `get_status` verified a Doubao edition when the request's client name,
   lowercased and without punctuation, was "doubao", "doubaowork", "豆包" and so on (`AIConnectClient.manualClient(named:)`).
   That name is the MCP client's own `clientInfo.name`, which any script chooses. Reproduced on 2026-12-05 against origin/main
   `b060d19e` with a staged test app: a plain stdio client named "doubao", run from Python and unrelated to Doubao, turned
   `doubao` into `verified_this_session`; a second one named "Doubao Work" then verified `doubaoWork` too (both tiles showed
   verified because the first read's Desktop verification still stood in that session).
2. **Any process inside Doubao's bundle counted as Doubao's connector.** `MCPLocalClient.doubaoParentName` walked up from the
   helper's parent executable and accepted any enclosing app with a Doubao bundle identifier. Doubao's agent runs commands as
   `/bin/bash` under `AgentInfraService` and its file tools under `file_utils_host`, both inside Doubao's bundle (seen on
   2026-12-05). A helper the agent starts directly, or through `exec`, has such a parent.
   Which of the two fired on 12-04 is not known: the agent's script and its process chain were not captured. Either is
   enough.
3. **Why it looked handled.** #579 recognized Doubao Work's real connector (its nested `McpHelperWorker`) and checked that an
   unknown name cannot verify. No check tried a client that names itself after Doubao, or a parent inside the bundle that
   is not the connector's worker; Doubao Desktop was covered by fixtures only. Doubao's real connector names itself `rmcp`,
   so a true verification never needed the name at all.
4. **The trigger was the text.** The universal chat instruction asks the AI app to connect SkyCut itself. In a Doubao work
   task that means starting the helper from a terminal; in a 对话 there is no local computer to use.

## Fix

- **Verification only through the helper's attestation.** `MCPBridge.Request.host` is new and set only by the helper, from
  its own parent process (`MCPLocalClient.doubaoHost`): the parent's executable must be `McpHelperWorker` inside Doubao
  Desktop or Doubao Work. The router verifies only with `AIConnectClient.verifiedClient(tool:failed:host:)`: a successful
  `get_status` with a Doubao host. A client's name never verifies (`manualClient(named:)` is gone). The helper still shows
  Doubao's connector as "Doubao Work"; `host` stays a display hint, never an authorization. A helper only talks to its own
  app's socket (`MCPBridge.socketPath(bundleIdentifier:)`) and an update swaps the whole bundle at quit, so a newer helper
  never meets an older App that would read "Doubao Work" by name.
- **One tile** 「豆包工作」 / "Doubao Work" for both apps (user, 2026-12-05), id `doubaoWork`; the eighth grid cell stays empty.
- **The Doubao sheet**: three steps with Doubao's real labels; "Copy program path" (in quotes when needed: Doubao splits
  「命令」 at spaces, which broke the Beta's path) and "Copy message for Doubao" (「复制发给豆包的消息」) with a Doubao-only text
  ("Copy to AI chat" stays on the other sheet: its "chat" is the gloss of 对话 in the hint). That text asks for one
  `get_status` through the skycut connector, makes the model answer with the way into a work task whenever it cannot use
  the connector, and forbids starting or ending processes and changing Doubao's files. The line after copying says to paste
  into 「工作任务 · 本地电脑」, not into a 「对话」.
- Files: `Sources/SrtFlowMCPKit/MCPLocalClient.swift`, `MCPBridge.swift`, `Sources/SrtFlowMCP/AppConnection.swift`,
  `Sources/SrtFlow/AIConnectClient.swift`, `AIToolRouter.swift`, `AIClientSetup.swift`, `AIClientSetupSheet.swift`,
  `AIDoubaoSetupSteps.swift`, `AIConnectSettingsView.swift` and the three string tables.

## Verification

- **Checks** (`scripts/check-mcp.sh`): `checks/MCP/ClientSetupChecks.swift` (the real worker paths of both apps attest;
  `AgentInfraService`, `file_utils_host`, the browser and main executables, `McpService`, shells, interpreters, Doubao's
  sandbox `node` and a `McpHelperWorker` outside Doubao do not; only a successful `get_status` with a Doubao host verifies;
  names never do; a real Doubao host survives the session stamp and the bridge's encode / decode, and `Request.host` can't
  be changed after `init`; the quoted program path), `checks/MCP/ProtocolChecks.swift` (the real helper, run by a client named
  "doubao", "Doubao Work" or "豆包", forwards no host) and `checks/MCP/router-wiring.sh` (only the router verifies, only
  through `request.host`; the helper's host comes only from `MCPLocalClient`).
- **Reverse verification** (2026-12-05): the router deciding from `call.request.host ?? call.request.client` turned the scan
  red; with any process in the bundle attesting, 6 checks went red; with the helper sending the client's name as its host,
  3; with the rule accepting names, 10 (19 of 12,261 together). Restored: all 12,261 passed.
- **Live**, staged app `com.srtflow.SrtFlow.db1.skystudiosmoke`: on the old build, clients named "doubao" and "Doubao Work"
  verified; on the fixed build, clients named "doubao", "Doubao Work", "豆包" and "rmcp" left the tile at `manual_setup`.
  Doubao 2.38.20's real connector ran the helper as `McpService` → `McpHelperWorker` → `skycut-mcp`, and its agent read the
  staged app's projects through it, including a random project name that was in no prompt.
- **Live through Doubao Work.app** (2026-12-05 10:45, on the fixed build `fee50d93`, a staged test app with a random
  project name that was in no prompt): Doubao Work 2.39.17's own connector ran the helper as launchd → `McpService` →
  `McpHelperWorker` (in DoubaoWork Browser.app's `McpService.xpc`) → `skycut-mcp`. Its agent read both open projects in 9 s,
  and the tile showed "Verified this session" (`get_settings`: `doubaoWork` = `verified_this_session`). Doubao Desktop passed
  the same read on the fixed build that day. Both runs used accessibility actions only, never the clipboard. The item is done
  in the manual list of [AI control (MCP)](../architecture/ai-control-mcp.md) section 8.

## Lessons

- A status that says "verified" must rest on something the client cannot simply claim: here, which process started the
  helper, never a name the client picks.
- To recognize a host by its process, name the exact process that does the job (the connector worker), not anything inside
  its bundle: apps run agents, shells and tools from the same bundle.
- A text that asks an AI app to connect SkyCut by itself makes agents with a terminal start and stop processes. Clients that
  are set up by hand get a read-only text with explicit limits.
- The long-term rule is in [AI control (MCP)](../architecture/ai-control-mcp.md) section 6, "Doubao Work".
