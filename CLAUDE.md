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

## 多轮 loop：回传通道只保证第一轮

Orca 的 worker 是**一次性**的。报完 `worker_done` 后 dispatch 就结算、capability 被吊销：

| | 第 1 轮 | 第 2 轮起 |
|---|---|---|
| 派活 | task spec（dispatch 注入） | `orca terminal send` |
| 回报 | `worker_done` 进信箱，**系统会提醒你** | 信箱走不通，心跳被拒 |

所以第二轮起**不会有任何东西叫醒你**。「我会自己去轮」是空话——协调者不是常驻进程，
只在被调用时才醒来。必须自己架闹钟：

```bash
# 后台跑，条件满足即退出 → 退出时你会收到 task 完成通知
idle=0; n=0
while [ $n -lt 120 ]; do n=$((n+1))
  if orca terminal read --terminal $T | tail -6 | grep -q 'ctrl+c to stop'; then idle=0
  else idle=$((idle+1)); [ $idle -ge 2 ] && { echo "空闲"; exit 0; }; fi
  sleep 20
done
```

判据是 agent 终端底部有没有 `ctrl+c to stop`（有=在跑）。连续两次判定空闲才算，避开瞬时状态。
另一条路是每轮 `worker-start --terminal <同一终端> --retry-of <旧dispatch>` 换个新
capability，但会把 task spec 再灌一遍，可能打断它当前思路。

## UI 类任务：worker 是手，协调者是眼

worker 看不见自己改的效果（cursor-agent 读不了图）。所以：

- **渲快照和视觉评审只由协调者做**。也别让 worker 碰 simctl——模拟器是共享的，
  而且 `launchctl setenv UI_SNAPSHOT_OUT` 忘了 unsetenv 会污染机器（见 [[ui-snapshot-harness-env]]）。
- spec 里明确写「不要断言『现在好看了』，你没看见，说了也不算数」。
- **容易出错的是当眼睛的那个，不是当手的那个。** 实测六轮：worker 零失误，
  协调者五次判断出错——伪需求、没翻完 harness 就断言没覆盖、量错指标方向、
  差点报快照假象当 bug、WCAG 公式漏了 gamma 线性化。

所以每个结论派出去之前，先问自己**这个判断的证据是什么**：
- 说"某处对比度低" → 先量一个**已知没问题的元素**当基准（白卡 vs 底色只有 1.06:1
  却完全读得出来，问题从来不是对比度大小而是方向）
- 说"某分支没覆盖" → 把 harness 从头翻到尾，别只看前两个用例
- 说"截图里有 X 问题" → 先确认 X 不是快照工具的假象（快照渲染环境跟 app 不一致时
  会凭空产生系统蓝之类的假阳性）
- 用公式算 → 先验证公式本身（WCAG 对比度要先做 gamma 线性化，不是 0-255 加权和）
