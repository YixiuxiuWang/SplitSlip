# 派活与验收（Orca 多 agent 协作）

这个仓库的活经常拆给多个 coding agent 并行做，Claude 当协调者。下面是定死的规矩。

## 三级分工

Orca **没有**自动路由——派给谁由协调者在 `worker-start --agent` 里决定。
难度只能读过代码才判得出，所以这一步永远是人工判断，不要指望自动化。

| 层级 | Agent | 什么活 |
|---|---|---|
| 协调 + 难题 | `claude` | 跨模块判断、要读大量上下文、要做设计取舍、验收别人的产出 |
| 中等 | `codex` | 边界清晰、判据明确的活：写测试、局部重构、有确定验收标准的实现 |
| 简单 | `cursor`（Grok，便宜） | 零判断的机械活：改可见性、加注释、批量对齐、模式化替换 |

**协调者自己不写实现**，除非活小到不值得起一个 worker。

## 派活前的检查表

每条都踩过坑，别省：

1. **必须显式 `--base-branch <当前分支>`**。默认基线是仓库注册的 base ref，
   不是你所在的分支。曾经因此切出不含目标文件的 worktree，worker 直接失败。
2. **文件边界写进 spec**：「只碰 X，不许碰 Y，另一个 worker 在那边」。并行任务
   必须文件不重叠，否则最后合并你受罪。
3. **把这台机器的环境坑一次性写进 spec**（worker 是冷启动，什么都不知道）：
   - CocoaPods 在 conda 里：`source /opt/miniconda3/etc/profile.d/conda.sh && conda activate pods && export LANG=en_US.UTF-8`，
     pod 在 `/opt/miniconda3/envs/pods/share/rubygems/bin/pod`；新 worktree 要在 `ReceiptSplitterApp/` 里 `pod install`
   - 开工程用 `.xcworkspace`，不是 `.xcodeproj`
   - 新增测试文件要手工注册进 `project.pbxproj`（PBXBuildFile / PBXFileReference / group / Sources 四处）
   - `xcodebuild` 加 `-parallel-testing-enabled NO`，并用 `-derivedDataPath ./DerivedData`
     指到 worktree 内——**不许动全局 `~/Library/Developer/Xcode/DerivedData`**（那是共享的）
   - 环境变量传不进模拟器测试进程，要用 `TEST_RUNNER_` 前缀
   - 基线：Core `swift test --package-path ReceiptSplitterCore`，App 用上面的 xcodebuild
4. **验收标准写成动作，不是形容词**。「写完测试」不算标准；「把 X 改坏，测试必须变红，
   报告里写明你观察到的红绿」才算。
5. **禁止顺手改**：发现约束不成立、两边行为不一致时，停下来用 `orchestration ask` 报告，
   不许改一边去迁就另一边。最有价值的产出往往就是这个「不成立」的发现。

## 验收：不要相信「全绿」

worker 报「测试全绿、约束都成立」时，**「全绿」本身说明不了任何事**——测试可能写得空。

收到 `worker_done` 后至少做三件：

1. **自己跑一遍测试**，不转述它报的数字。
2. **变异测试**：把实现改坏，确认声称守着约束的测试真的变红。实测过三次变异里有一次
   没被抓到，那次挖出了真问题（跨模块复刻的常量无人锁）。
3. **核对它引用的兜底机制真的存在**（比如它说「下游会标红」，就去看那个 detector 在不在）。

⚠️ **变异后还原用文件备份，不要用 `git checkout --`**。worker 的改动通常还没提交，
`git checkout` 会连它一起冲掉（踩过，丢过一次 worker 的工作）。

## 限额与续跑

- Orca **没有**撞限额自动续跑的机制（`autoResume`/`waitForReset` 在包里零命中）。
  撞了就是 dispatch 标 `failed`/`paused`，不会自己重来，也不会改派别家。
- agent **读不到任何一家的额度**，CLI 没有这个命令，只有状态栏 UI 有。
  所以只能按难度调度，不能按剩余额度调度。
- **恢复上下文的正确姿势**：worker 终端默认 `retained`，限额恢复后直接
  `orca terminal send --terminal <handle> --text "继续"`，上下文完整保留。
- `worker-start --retry-of` 是**冷启动新 agent**，只继承 task spec，**不继承上下文**。
  要保上下文必须同时给 `--terminal <保留的 handle>`。
- worker 跑完 `worker_done` 后 agent 循环就结束了，**不会再读 orchestration 信箱**。
  这时要联系它，直接 `terminal send`，别发 orchestration 消息。
