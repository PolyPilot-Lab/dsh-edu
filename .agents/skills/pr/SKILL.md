---
name: pr
description: Open or update a pull request in PolyPilot-Lab/dsh-edu or PolyPilot-Lab/dsh-edu-dev under the DSH-EDU PR-First workflow, including writing or rewriting its description. Use for every completed DSH-EDU change by any tool or agent, and for /pr.
---

Ship every completed and verified DSH-EDU change as a clean Pull Request a reviewer can understand from the description alone: why it exists, the shape of the implementation, and what was actually verified. 所有开发 DSH-EDU 的工具与 Agent（Claude Code / Codex / Antigravity / Cursor / Copilot / 子代理 / Swarm）均须采用此 PR-First 方案：**做完即提 PR，合不合并由维护者另行决定**。

1. 一个 PR 一个主题。确认改动有明确目标并与相关 issue 关联（如有）。
2. 从目标基准分支（默认 `origin/main`，若需避免与开放中的集成 PR 冲突可基于对应分支堆叠）切出独立分支或独立 `git worktree`，绝不混入其他并行线程的改动。只暂存明确路径（禁 `git add .`/`-A`），提交信息用 `type(scope): summary`。
3. 推送到独立分支（分支 upstream 是它自己，**绝不直接 push 到 `main`**）。若 macOS 下 HTTPS 推送 > 1 MiB 出现 `HTTP 401` / `curl 56`，使用 `git -c http.postBuffer=524288000 -c http.version=HTTP/1.1 push origin <branch>`。
4. 读完整 diff 与相关代码，确认能解释所有权与行为；收集实际跑过的验证。
5. 用仓库内的 [PR 模板](../../../.github/PULL_REQUEST_TEMPLATE.md) 写正文：
   - **Why the change**：一句话。
   - **Special things to note**：1–3 条 reviewer 提醒；未运行的检查也写这里。
   - **Change outline**：最少的图（文件树/调用链/关键形状），每图一句说明，不写逐文件流水账。
   - **Verification**：实际执行的命令与结果；真机/桌面区分写清。
   正文用中文，一个人对另一个人说话。
6. 多 remote 仓库须显式指定 `-R`：用 `gh pr create -R PolyPilot-Lab/dsh-edu --base main --head <branch> --body-file ...`（或 `-R PolyPilot-Lab/dsh-edu-dev`）发布，再用 `gh pr view -R <owner/repo>` 确认渲染结果。**严禁合并 PR 或开启 auto-merge**；报告 PR URL、head SHA、验证结果与 CI 状态，并在协作工具中关联该 PR 链接。
