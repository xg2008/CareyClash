---
name: careyclash
description: Inspect CareyClash Windows v1.07 and manage authorized routing with seven MCP tools.
---

# CareyClash Windows v1.07

Run `careyclash-cli mcp` for stdio. Use the desktop grants for local access or Tailscale HTTP on port 29093. Read `careyclash://status`, `careyclash://routing` and `careyclash://audit` first. Check the lease and permissions. Preview writes with dryRun and retain the snapshotId when provided.

| Tool | Use |
| --- | --- |
| careyclash_status | Read status, pendingConfirm, warp and netwatchAnomalyCount |
| careyclash_nodes | List, test and select authorized nodes or refresh a subscription |
| careyclash_routing | Explain routes and manage agent rules. Pass the complete ids array to rule-reorder |
| careyclash_diagnostics | Use netwatch-snapshot, ai-health, full-diagnose, traceroute or close-conn. A single disconnect needs proxy_control and id |
| careyclash_control | Manage core state. Use confirm-config only after verifying connectivity or rollback-pending to undo |
| careyclash_audit | Read audit-list and snapshot-list, then preview rollback-apply |
| careyclash_warp | Read status or test. Registration and enable or disable require control. Keep CareyAI isolated |

Use `careyclash-cli schema` for exact parameters. Never request credentials or change grants. Registration contacts Cloudflare and requires consent to its terms. Stop when a lease expires or an AI exit is locked. Mobile export is local CLI only. Never transmit a share link to an agent.
