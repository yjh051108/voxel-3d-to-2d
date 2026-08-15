# 压缩三维为二维：大语言模型体素空间推理的实证研究

Compressing 3D into 2D: An Empirical Study of Representation Formats for Voxel Spatial Reasoning in Large Language Models

**博客（首页）**：https://yjh051108.github.io/voxel-3d-to-2d/
**论文全文**：https://yjh051108.github.io/voxel-3d-to-2d/paper.html

## 这是什么

一次真实的模型能力实验（26 次 DeepSeek API 调用，deepseek-v4-flash / reasoningEffort=max），系统对比三种表示方式在体素空间推理中的表现：

| 表示方式 | 说明 |
|---|---|
| **A · 直接 3D 坐标** | 输出全部方块的 [x,y,z] 列表 |
| **B · Y 层 2D 切片** | 按楼层输出 8×8 二维网格，堆叠成三维 |
| **C · 正交三视图** | 顶视图/正视图/侧视图三张投影 |

五类任务：精确规格建小屋、坐标旋转变换、螺旋楼梯塔（规则推导）、自由生成乡村小屋、重力物理。全部结果由确定性校验器（线性代数投影、逐格比对、一致性检查）评分。

## 主要结论

1. **精确规格下三种表示全部满分**（IoU=1.000 × 18 次）——表示方式不是精确任务的瓶颈；
2. **自由生成下 2D 切片显著更优**：切片两次都建成结构完整的小屋（实心地板/2 格门/窗/烟囱），直接坐标两次都建成"壳"式缺陷结构（环形地板/悬空屋顶/1 格门/缺窗）；
3. 自由生成时三视图跨视图一致性不可靠（0 违规 vs 24 违规）；
4. 列式物理（重力）两种表示均精确。

工程范式：**二维作为推理画布，三维一致性交给确定性代数**——体素世界以逐层切片为状态，模型只做 2D 层编辑，堆叠/投影/重力/一致性由代码兜底，生成后跑不变量校验并自动修复。

## 复现

```powershell
# 需要 DeepSeek API Key（环境变量 DEEPSEEK_API_KEY）
pwsh -File experiment/probe.ps1    # 阶段一：精确规格小屋
pwsh -File experiment/probe2.ps1   # 阶段二：旋转/楼梯塔/烟囱三视图
pwsh -File experiment/probe3.ps1   # 阶段三：自由生成/重力
```

校验器均为确定性代码；`experiment/run*/raw-*.json` 保存了全部 26 次原始 API 响应，可用 `rescore-*.ps1` 离线重算。

## 目录

```
index.html                 博客（首页）
paper.html                 论文全文
assets/                    样式
experiment/
  probe.ps1 / probe2.ps1 / probe3.ps1   三阶段实验驱动（含全部提示词）
  rescore-c.ps1 / rescore3.ps1          离线重算
  debug-c.ps1 / debug-b1.ps1            解析调试
  REPORT.md                             实验报告（方法学备注）
  run/ run2/ run3/                      26 次原始 API 响应 + 结果汇总
```

## 方法学备注

- 每条件 n=2~3，结论为方向性；
- 过程中修正了三处评分/解析缺陷（C 条件真值规格不符、解析器过严、台阶检查不完整），修正后全部离线重算；
- 网格评分含方向翻转容错（行翻/列翻取最优），不算能力加分；
- "悬空块"指标对"屋顶横跨空心室内"会误报（Minecraft 中石材合法悬空），最终以室内地板实心率+门窗烟囱特征为准。

---

论文与博客内容由真实实验生成。许可：MIT。
