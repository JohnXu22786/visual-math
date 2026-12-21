# Visual Math v0.3 接手提示词

请接手 [JohnXu22786/visual-math](https://github.com/JohnXu22786/visual-math) 的 v0.3 数学功能队列。按 queue-auto 模式执行，只处理剩余的 [#68 常微分方程数值解、方向场与流线](https://github.com/JohnXu22786/visual-math/issues/68)，最后核验 [#60 数学核心路线图](https://github.com/JohnXu22786/visual-math/issues/60)。请用中文汇报。

## 从 GitHub 恢复

使用你自己的环境和凭据，遵循当前环境的项目规则。若没有仓库，先运行以下命令。

    git clone --branch v0.3 https://github.com/JohnXu22786/visual-math.git
    cd visual-math

已有仓库则保留本地修改。执行 git fetch origin，读取 BRANCHING.md、#68、#60 的最新正文及评论，检查已有 PR 和远端提交，避免重复实现。从最新 origin/v0.3 创建独立工作树和功能分支，例如 feature/68--ode-streamlines。目标分支为小写 v0.3。交接文档所在分支仅供阅读。

暂停时 v0.3 位于 d255f3fa2cd80e06fb77abcd5f3198ba00b55e21，未启动 #68，无待合并的 v0.3 PR。此前 15 项均已合并且已关闭，按 issue → PR 顺序为：

- #33 → #487、#62 → #486、#63 → #488、#61 → #493、#65 → #496
- #64 → #489、#66 → #498、#67 → #497、#75 → #490、#74 → #491
- #70 → #499、#69 → #500、#73 → #492、#71 → #494、#72 → #495

## 实现与验收

1. 优先检查 #73 的 lib/src/models/vector_field.dart、lib/src/widgets/vector_field_dialog.dart 和 lib/src/widgets/math_canvas.dart，复用现有表达式、方向箭头、平衡点搜索和坐标转换。ODE 控件仅出现在 2D 视图。
2. 支持 y′=f(x,y) 和二维自治系统 x′=P(x,y)、y′=Q(x,y)。支持多个初值、积分区间、步长或容差，绘制方向场及轨线，展示平衡点候选及残差。标明自变量、实际积分范围、误差估计与停止原因。
3. 遇到非有限值、奇点、爆炸或步长失败时安全终止，保留有效轨线，避免跨断点连线。区分正常到达边界和未收敛。说明有限轨线不能代表完整相图。
4. 用 y′=y、初值 y(0)=1 核对指数解和步长收敛，用旋转场 (-y,x) 检查方向及半径漂移，用 y′=y² 验证接近爆炸时的处理。覆盖多初值、无效表达式、窄屏和 2D/3D 菜单隔离。

## 验证与交付

参考 .github/workflows/v03-sdk.yml。上次使用 Flutter 3.47.8，在根目录、example 和 examples/sdk_consumer 各执行 flutter pub get。检查改动文件格式，在根目录运行 flutter analyze --fatal-warnings --fatal-infos 和 flutter test，在 examples/sdk_consumer 运行 flutter test。上次合并结果为包测试 1437 通过、1 跳过，SDK 示例 12 通过。部分历史包测试曾间歇失败，macOS 和 iOS 构建曾长期排队，需重新核对当前提交的检查结果。

完成代码审查和测试后，推送功能分支到 GitHub，创建一个以 v0.3 为目标的 PR，关联 #68。通过交付检查后正常 squash 合并，拉取并核实远端合并结果，再手动关闭 #68。逐项对照 #60，全部满足才关闭路线图。若有阻塞，保留未完成 issue 并说明原因。不要扩展到其他任务或发布版本。最终报告 PR 链接、合并 SHA、测试、CI 未完成项和 issue 状态。
