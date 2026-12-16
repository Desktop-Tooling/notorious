---
name: notorious
description: >-
  Use when creating, reading, searching, updating, pinning, organizing, or
  deleting local notes, scratchpads, sticky notes, or interactive checklists in
  Notorious via CLI (`notorious`, `note`, `noto`).
---

# Notorious CLI

Drive Notorious directly via its FreeCLI `--json` interface (`notorious`, `note`, or `noto` — no MCP server needed).

## Commands

```powershell
notorious list --json
notorious list --folder Inbox --pinned --json
notorious get "<id-or-title>" --json
notorious search "<query>" --json
notorious create --title "Release checklist" --folder Work --checklist --json
notorious update "<id-or-title>" --append "`n- Follow up" --pin --json
notorious checklist "<id-or-title>" to-checklist --json
notorious checklist "<id-or-title>" add "Verify installer" --json
notorious checklist "<id-or-title>" toggle 1 --json
notorious checklist "<id-or-title>" to-note --json
notorious folders --json
notorious delete "<id-or-title>" --json
notorious open "<id-or-title>"
```
