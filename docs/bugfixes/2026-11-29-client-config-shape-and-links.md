# 2026-11-29 Connect AI could discard a malformed server list or replace a configuration symlink

## Symptom

While adding more clients, scratch copies exposed two ways a configuration could be damaged. Connecting against a JSON server list stored as an array discarded its contents. Editing a symlinked config replaced the link, leaving the managed dotfile with the old settings.

## Root cause

The JSON edit treated a failed dictionary cast like an absent setting. The atomic file write targeted the link itself. Existing tests checked backups but never inspected the link or the target after editing.

## Fix

The shared JSON editor rejects an unexpected server-list type on addition and removal. The writer resolves the target, propagates read failures, coordinates the edit and keeps the permission-matched backup beside the named config. A missing symlink target is refused. On reconnect, existing environment and other local server preferences survive.

## Verification

The added configuration checks failed with the old implementation for both malformed-list edits, the link identity and its target content. The same checks passed with the fix. The checks also cover a missing symlink target, a no-op disconnect, an unreadable file, and preservation of custom options. A separate status assertion checks that a disabled entry does not count as connected.

## Lessons

Check the source, the backup and the file identity after a configuration edit. The [client settings contract](../architecture/ai-control-mcp.md) records these requirements for every supported client.
