# Learning OS 原生 iOS / iPadOS 版本架构与全功能实施方案

> **基线仓库**：`/home/eh/learning-os-preview`（当前最新主线 `feat/collection-preview`，2026-11-26）  
> **目标形态**：同仓新增 `ios/` 原生 SwiftUI 工程 + 最小向后兼容 Django 后端扩展 + GitHub Actions 未签名 IPA 自动构建  
> **设计原则**：iPadOS 优先兼顾 iPhone、纯正 Apple HIG 设计语言、轻量化安装包（按需本地缓存 + 离线读写队列）、v1 即对齐 Web 端 Timer / Drill / EI 全功能

---

## 1. 总体架构总览

```mermaid
flowchart LR
    subgraph iOSApp["LearningOS Native App (iPadOS + iOS, SwiftUI)"]
        UI["Apple HIG UI Layer\niPad NavigationSplitView + Inspector\niPhone Adaptive TabView + Mini Timer Bar"]
        State["Domain Stores & Engines\nTimer / Drill / EI / WallTimer v1 / Image Stitcher"]
        Sync["Offline-First Sync Engine\nNWPathMonitor + FIFO Outbox + 409 Conflict Resolver"]
        Cache["Local Storage (~0MB Initial)\nSQLite Structured Cache + LRU Media Disk Cache + Keychain"]
        UI --> State --> Sync --> Cache
    end

    subgraph Backend["Django Backend (learning-os-preview, 100% Web Backward-Compatible)"]
        Auth["MobileTokenAuthentication\n(Bearer Token in Keychain)\n+ 保留原有 Session/CSRF/Passkey"]
        WS["Workspace Selector\nX-Learning-Workspace: drill | ei\n+ 保留原有 Host / Nginx 路径路由"]
        API["现有全部 REST API\nTimer (/api/*) + Drill/EI (/api/drill/*)\n+ ETag 304 题图 + Idempotency"]
        Auth --> WS --> API
    end

    Sync -- "HTTPS + Authorization: Bearer\n+ X-Learning-Workspace\n+ X-Learning-User-ID" --> Auth
```

---

## 2. 后端最小化兼容改造（零破坏、可安全回滚）

严格遵循 [`.codex/DEVELOPMENT_WORKFLOW.md`](file:///home/eh/learning-os-preview/.codex/DEVELOPMENT_WORKFLOW.md)：**不改题库表、不改现有学习记录语义、不破坏 Web/PWA Cookie/CSRF/Passkey 流程**，仅做以下 4 处精准增量适配：

### 2.1 原生端 Bearer Token 认证（支持密码登录 + Passkey 网页授权）
现状问题：DRF 目前仅启用 `SessionAuthentication`，依赖浏览器 `sessionid` + `csrftoken` Cookie 与 `CSRF_TRUSTED_ORIGINS`，原生客户端无法稳定管理跨子域 Cookie 及 `<img>` 鉴权。

**改造方案**：
1. 在 `tracker/models.py` 新增轻量模型 `MobileAuthToken`（仅 1 个纯增量迁移，可安全共存/回滚）：
   - 字段：`user (FK)`、`token_hash (SHA-256, unique)`、`token_prefix (前8位用于展示)`、`device_name`、`platform`（`ios`/`ipados`）、`created_at`、`last_used_at`、`expires_at`（默认 90 天，活跃自动顺延）、`revoked_at`。
   - 原文 Token 仅在签发时返回一次，数据库只存 SHA-256 摘要（与项目 `LaunchToken` / `InviteCode` 安全设计一致）。
2. 新增 `tracker/mobile_auth.py` 中的 DRF `MobileTokenAuthentication`：
   - 当请求携带 `Authorization: Bearer <raw_token>` 时直接校验签发并跳过 CSRF（因不依赖 Cookie）；无 Bearer 头时完全回退到现有 `SessionAuthentication`。
   - 接入 `REST_FRAMEWORK['DEFAULT_AUTHENTICATION_CLASSES']` 后，**全站 70+ 个 Timer/Drill/EI API 以及 `/api/drill/assets/<id>/` 题图与 PDF 接口自动获得原生鉴权能力**，同时保留 `ETag` / `304 Not Modified` 优化。
3. 新增移动端认证端点（`tracker/mobile_api_views.py`）：
   - `POST /api/mobile/auth/login/`：账号密码登录，复用账号 `is_active` 检查与现有 IP 失败限流，签发 Token 并一次性返回 `{ token, expires_at, user, preferences, server_capabilities }`。
   - `GET /api/mobile/auth/web-handoff/` + `POST /api/mobile/auth/exchange/`：支持 Passkey-only 账号通过 iOS `ASWebAuthenticationSession` 完成 Face ID/Touch ID 登录后，签发 60 秒一次性 `code` 回调 `learningos://auth-callback?code=...` 换取长期 Bearer Token。
   - `GET /api/mobile/auth/sessions/`、`POST /api/mobile/auth/logout/`、`POST /api/mobile/auth/sessions/<id>/revoke/`：原生设备登录态查看与吊销。

### 2.2 单一入口工作区头 `X-Learning-Workspace`
现状问题：[`drill/views.py`](file:///home/eh/learning-os-preview/drill/views.py) 的 `request_workspace(request)` 目前仅通过 `Host` 头（`drill.ehzsy.site` / `ei.ehzsy.site`）或 Nginx 路径前缀（`/drill/`、`/ei/`）区分 Drill 与 EI。

**改造方案**：
- 扩展 `request_workspace(request)`：仅对 `/api/drill/*` 请求，当请求显式携带合法请求头 `X-Learning-Workspace: drill` 或 `X-Learning-Workspace: ei`（且已认证或为 API 视图）时，优先按该头解析工作区；不传该头时**100% 沿用现有 `Host` 解析逻辑**。
- 效果：iOS App 只需配置**一个服务器地址**（如 `https://47.95.10.128` 或 `https://timer.ehzsy.site`），通过请求头无缝切换 Timer / Drill / EI 三个工作区，无需维护三套域名或 Cookie 状态。

### 2.3 离线回放幂等性与移动端元数据补齐
现状盘点显示，后端已有非常扎实的基础：
- `POST /api/drill/questions/<uuid>/attempts/` 已有 `submission_key` UUID 幂等。
- `POST /api/sessions/` 对同科目已返回 `reused: true`。
- `PATCH /api/user-preferences/` 已有字段级 `base_revisions` CAS 乐观锁。
- `POST /api/drill/questions/<uuid>/state/` 已有 `version` 乐观锁。
- `GET/HEAD /api/drill/assets/<id>/` 已有零 `bytea` 读取的 `ETag` `304` 路径。

**小幅补强**：
- 新增轻量化 `GET /api/mobile/bootstrap/` 聚合引导接口（一次往返返回 `user`、`preferences`、`server_time`、`features`、`sprint_available`、`active_session`、`workspaces` 摘要），让 App 冷启动从多次串行请求降为 **1 次首屏请求**。
- 为离线易重复提交的非幂等写接口（`POST /api/issues/`、`POST /api/drill/errata/`）增加可选 `Idempotency-Key` 轻量防重（基于现有 Django file cache 短 TTL 去重，无需新建重表），防止弱网离线队列重试产生重复记录。
- `POST /api/drill/questions/<uuid>/attempts/` 确认支持离线记录的 `wall_v1` 耗时提交（遵循现有 ≤30 分钟上限与 `timing_omit` 语义，不篡改服务端核算口径）。

---

## 3. 原生 iOS / iPadOS UI/UX 架构（纯 Apple HIG）

完全摆脱 Web 端旧式布局与 Safari/PWA 痛点（如键盘偏移、`<dialog>` 限制、剪贴板缩放 hack），以 **iPadOS 17+/18+ 生产力工具标准** 设计，并针对 **iPhone 竖屏单手操作** 深度适配。

### 3.1 信息架构与自适应导航

| 形态 | 导航骨架 | 核心交互特性 |
|---|---|---|
| **iPad（Regular 宽屏，主战场）** | `NavigationSplitView` 侧边栏 + 主内容区 + 可折叠右侧 `.inspector` | 侧边栏顶部提供 **Timer / Drill 数学 / EI 892** 原生分段/菜单切换，下方按 Apple HIG 分组展示对应工作区入口；支持 iPadOS Split View / Slide Over 与笔记软件（GoodNotes / Notability / Freeform）并排使用 |
| **iPhone（Compact 窄屏）** | 原生 `TabView`（4+1 栏：`今日计时`、`数学 Drill`、`专业课 EI`、`洞察/趋势`、`设置`）+ 顶部悬浮 **Active Timer 迷你状态条** | 单手拇指区底部操作栏、`.sheet` 分段抽屉（`.medium` / `.large`）、下拉刷新、原生触觉反馈（`.sensoryFeedback`） |

### 3.2 解决 Web/PWA 历史痛点的原生能力
1. **原生做题画布 + 无痛题图复制与拖拽（iPad 杀手级体验）**：
   - 使用 `UIViewRepresentable` 封装 `UIScrollView` + `UIImageView` 实现 60/120fps（ProMotion）无卡顿缩放、双击放大、多图拼接渲染。
   - 内置 **CoreGraphics 多图纵向拼接 + 1×–8× 倍率缩放引擎**，直接写入 `UIPasteboard.general.image`（同步 `UserPreferences` 中的倍率预设与自动复制开关），并支持 **iPadOS 原生 `.draggable` 拖拽题图直接落入分屏中的 GoodNotes/Notability**！
2. **原生笔记编辑（根治 Apple PWA 键盘偏移）**：
   - iPad 上笔记与诊断位于原生 `.inspector` 面板，iPhone 上位于原生 `.sheet`，完全由系统原生 Safe Area / Keyboard Avoidance 驱动，彻底告别 Safari VisualViewport 键盘跳动问题。
3. **原生外接键盘快捷键（iPad Magic Keyboard）**：
   - 完整对齐 Web 端做题与考试键位：`←`/`→` 切题、`F` 收藏、`N` 待复习、`M` 已掌握、`Q` 滚动预览、`U` 撤销、`A` 切换答案（考试未结束严格锁定）、`P`/`X` 全屏切换、`⌘K` 全局搜索、`⌘I` 开关右侧检查器；自动在输入框聚焦或中文 IME 组合时静默放行。
4. **原生图表与公式渲染**：
   - 全部统计图表（Timer 每日时长/首启时间、20 天冲刺进度、Drill/EI 练习趋势与 7 日均线、诊断准确率趋势与错误分布、892 五科得分柱状图）均使用 Apple 原生 **Swift Charts** 重绘，支持手势长按查看精确气泡与深浅色自适应。
   - 含复杂 LaTeX 的 Markdown（Session 笔记、答案解析、892 批阅报告、信号公式）采用轻量本地离线 KaTeX 渲染器（精简静态资源 < 600KB，零外网依赖、原生自适应深浅色与字体缩放）。
5. **系统级融合**：
   - 保留 Launch/Disturbance Shortcut URL 管理与一键跳转 `shortcuts://`，并支持原生 Share Sheet 导出 CSV / JSON / Markdown 与试卷 PDF（`QuickLook` 原生预览 + 标记导出）。

---

## 4. 完整 Web 功能对齐清单（v1 全量覆盖）

### Workspace A：Timer（学习计时与复盘）
- **今日（Today）**：考试倒计时与私密展示区、**20 天冲刺目标面板**（`standard` ↔ `sprint20` 切换、起始日、681 分钟四科净目标 + 额外任务拆分 + 227 小时总进度条与 20 天日历）、标准每日/数学目标卡、**计时控制卡片**（快捷预设/4 级层级预设选择器/4 科目启动、计时中隐藏实时读数保持专注、冲刺模式暂停/继续、干扰次数显示、放弃确认、完成弹窗含 A–F 效率等级/标签/近期标题/Markdown 实时预览与本地草稿自动保存、标准模式 <25m/>12h 规则一致）、今日科目分布、活动热图（点击日期弹出 **24 小时时间轴与当日 Session 抽屉**）。
- **趋势（Trends）**：7D/30D/60D/180D 切换，Swift Charts 每日时长图（含 5h 基准线）与首启时间折线图、周/月/科目/Top10 标签/Top10 预设任务分解。
- **记录与详情（Sessions & Detail）**：筛选（科目/状态/仅含 Markdown/搜索）、分组（日期/科目/状态/无）、排序、行内快速预览、完整文章阅读与全屏沉浸模式、Markdown 编辑（本地草稿保护）、28 天复习频次图、**公开分享链接创建/过期时间/复制/吊销**（及匿名分享阅读器）。
- **问题本（Issues）**：7 类问题创建/编辑/解决状态切换/删除、状态/科目/类型筛选与分组。
- **全局搜索（`⌘K`）**：Session + Issue 跨实体防抖搜索与历史缓存。
- **设置（Settings）**：账号与 Passkey（`ASWebAuthenticationSession`）、外观/10 种强调色/5 级字号/中英日语言同步（含冲突解决 UI）、三工作区侧栏自定义、超管实例运行时配置、标签与 4 级任务预设管理、服务端 AES-256-GCM 静态加密开关、邀请码生成与吊销、CSV/JSON/Markdown 原生导出、Shortcut 启动/干扰令牌配置、**移动端专属：服务器地址管理 + 本地离线缓存容量统计与清理 + 同步队列状态**。

### Workspace B & C：Drill（数学）与 EI（892 专业课）
- **刷题队列（Practice）**：搜索框（本地目录 + 远程 `/search/suggestions/` 拼写/前缀建议）、高级筛选面板（来源分类、书目、知识点、题型组、考试题型、掌握状态、标签、收藏、稍后复习、结构题开关）、**账号同步的常用筛选预设（最多 10 个）**、题型统计折叠条、一键“只看未做”、继续上次/下一题 CTA、跳转全局预览。
- **核心做题页（Question Workspace + Fullscreen Reader）**：
  - 原生缩放题图与全屏阅读器（支持 `50%–250%` 缩放、双指捏合、多图分页、全屏悬浮操作条与实时计时显示）。
  - **Protocol-2 `wall_v1` 计时引擎**：5 秒预热倒计时、45 秒租约心跳（15s checkpoint）、30 分钟封顶自动剔除用时但保留作答、冲突恢复横幅（重新接管 / 重试上次 / 不计用时保存）。
  - **作答与深度诊断**：已掌握/待复习/重置/撤销（按 `expected_attempt_id` 安全撤销）、K0–K2 / M0–M2 / E0–E2 三维评价、8 类错误码（`A, B1–B3, C1–C3, D`）与主因选择、提示/看答案独立性标记、作答历史编辑、D0/D1/D3/D7 复习计划编辑（暂停/恢复/延后/自定义周期）。
  - **笔记与状态**：20,000 字笔记本地草稿 + 5 秒防抖保存 + `state_version` 409 冲突保护；收藏、稍后复习、题型纠偏弹窗（乐观锁审计）。
  - **效率工具**：1×–8× 题图拼接复制与拖拽（含进题/翻页自动复制偏好）、翻页策略（顺序/逾期/待复习/未做 + 自动跳下一题）、滚动预览、**学习计时提醒守卫（`StudyTimerGuard`：提醒/自动开启/关闭）**、原卷扫描图定位查看器（`SourcePaperViewer` 左侧题号锚点）、相似题（真题/练习）、单题分享、行内勘误提交。
- **专练模式（Special Practice）**：Agent 推送的固定有序题单列表、进入做题保留“专练 · 第 N/M 题”序号导航、全局预览、整单分享，**额外提供原生一键“离线缓存本专练”按钮**。
- **题单全局预览（Collection Preview）**：50 条分块懒加载虚拟滚动列表、页码/题号直达跳转、并发受控图片缓存管线、`409 COLLECTION_CHANGED` 自动重定位、点击直达全屏。
- **进度与趋势（Progress & Practice Trends）**：Drill 严选 / EI 307 题总目标进度、每日题量目标与截止日同步、7 日/14 日净覆盖完成预测、Swift Charts 每日柱状 + 7 日均线 + 目标线。
- **热图与活跃度（Heatmaps & Activity）**：章节/题目双模式热图、数学严选热图（含顶部与章节已做/掌握/未做/待复习数量与占比）、EI 核心严选热图（分科目/材料筛选）、7/20–12/19 全站与分书 9 级活跃日历、AI 学习分享面板（`LearningSharePanel` 创建/查看/吊销）。
- **EI 892 专属视图**：
  - 5 科严选（电路 / 信号 / 模电 / 数电 / 通信）：tier/bucket/kind/state/combined 筛选、紧凑/原题号模式、待复核披露、直接开练与全局预览。
  - **信号/四科公式 4 天闭卷背诵（Signal Formulas）**：双轨切换、闭卷默写输入框 + 逐项展开 + A/B/C 掌握评级、核心公式卡（LaTeX）、关联例题跳转、易错点与薄弱公式。
  - **EI 驾驶舱（Cockpit）**：892 考纲总览、分科覆盖率、A/B/C/D 知识点手动评级、官方考纲条目折叠查看、Top-12 间隔复习推荐。
  - **PDF 页码批量录入（Selected PDF Pages）**：按书目+页码范围先 Preview 再 Apply 批量写入诊断与笔记。
- **诊断中心与错题队列（Diagnostics & Queue）**：时间范围筛选、5 项解题能力 KPI、7 日趋势与错误分布 Swift Charts、科目对比表、高频薄弱知识点、逾期/按错误码筛选的重做队列。
- **考试与专注训练（Papers & Exam Grading）**：
  - 试卷列表与蓝图新建（含排除已掌握/待复习/冷却天数）。
  - 考试运行器：实时倒计时、**未结束严格答案锁**、逐题笔记自动保存、换题（`POST .../replace/`）、快捷键标记、试卷 PDF 原生查看/导出、试卷分享。
  - 批阅与回顾 3 模式：**AI 批阅报告**（总分红黑体醒目样式、五科得分仪表、Markdown 总结/漏洞/策略、逐题原题与答案自动展开、**5 字段乐观锁行内编辑**）、**自评分模式**（小题 0/满分切换 + 大题数值输入）、**整卷回顾模式**。
- **收藏 / 稍后复习 / 手感（Feel） / 历史与笔记洞察（Insight） / 勘误（Errata）**：完整对齐分页、筛选、笔记展开与预览入口。

---

## 5. 极小体积 + 按需离线缓存与同步引擎设计

1. **安装包体积控制（目标 < 6 MB）**：
   - **零预置题库与题图**，零重型第三方 SDK（仅使用 Apple 原生框架：`SwiftUI`、`UIKit`、`Charts`、`WebKit`、`QuickLook`、`Network`、`Security`、`AuthenticationServices` + 系统内置 `libsqlite3`）。
   - 仅内置极简图标集与精简离线 KaTeX 资源（~500KB）。
2. **三层本地存储（按 `serverOrigin + userId + workspace` 严格隔离，切换账号自动隔离）**：
   - **L1 Keychain**：仅存 `Bearer Token`、当前 `userId` 与服务器基础 URL。
   - **L2 SQLite 结构化缓存（`Application Support/LearningOS/cache.sqlite3`）**：
     - `api_cache(scope, key, payload_json, etag, updated_at)`：自动缓存浏览过的目录、题单、题目详情、热图、试卷、Session、Sprint 进度、偏好快照。
     - `question_cache(scope, uuid, summary_json, detail_json, state_json, last_accessed_at)`：看过的每一道题立即可离线查阅、翻看答案、写笔记、做复习。
     - `pending_mutations(id, scope, method, path, workspace, idempotency_key, body_json, created_at, retry_count, last_error, status)`：持久化离线写队列。
   - **L3 按需媒体磁盘缓存（`Application Support/LearningOS/media/<asset_id>_<sha256>`）**：
     - 浏览题干/答案图或预览图时自动落盘并记录 LRU 访问时间。
     - 联网重访时携带 `If-None-Match: "<sha256>"`；服务端返回 `304` 零流量复用本地文件。
     - 设置页提供缓存容量上限（默认 `500 MB`，可选 `200MB / 500MB / 1GB / 2GB`）、当前已用空间展示、按需“缓存当前专练/试卷”以及一键清理缓存。
3. **离线读写策略**：
   - **读路径（Stale-While-Revalidate + Offline Fallback）**：优先秒开本地缓存，后台静默刷新；断网时无报错平滑展示缓存内容，并在顶部显示轻量“离线模式”胶囊。
   - **写路径（Optimistic UI + Outbox Replay）**：
     - 离线提交做题结果（带 `submission_key` 与离线真实 wall-time）、修改笔记、收藏/稍后复习、更新公式评级、记录 Timer 暂停/完成、记录 Issue 时，立即更新本地 SQLite 与 UI 并入队。
     - `NWPathMonitor` 检测到恢复联网或 App 回到前台时，按 FIFO 顺序自动回放；遇到 `409` 版本冲突（如 Web 端同时改了同一题笔记或偏好）时暂停该条并弹出原生对比选择弹窗（保留本地 / 采用服务端 / 合并），**绝不静默丢数据**。

---

## 6. 工程结构与 GitHub Actions 未签名 IPA 流水线

在 `/home/eh/learning-os-preview` 中新增：

```text
learning-os-preview/
├── tracker/
│   ├── mobile_auth.py              # MobileTokenAuthentication + Token 生成/校验
│   ├── mobile_api_views.py         # /api/mobile/auth/* & /api/mobile/bootstrap/
│   ├── migrations/0024_mobileauthtoken.py
│   └── test_mobile_api.py          # 认证、隔离、工作区头、幂等与 ETag 测试
├── drill/
│   └── views.py                    # request_workspace 兼容 X-Learning-Workspace 头
├── ios/
│   ├── project.yml                 # XcodeGen 声明式工程配置（iOS 17+, iPad + iPhone）
│   ├── LearningOS/
│   │   ├── App/                    # App 入口、RootShell、WorkspaceRouter、Shortcuts
│   │   ├── Core/
│   │   │   ├── Network/            # APIClient、AuthManager、Keychain、Bootstrap
│   │   │   ├── Storage/            # SQLiteStore、MediaDiskCache、OfflineOutbox、SyncEngine
│   │   │   ├── Timing/             # WallTimerEngine (Protocol 2)、StudyTimerGuard
│   │   │   ├── Media/              # ImageStitcher (1x-8x)、UIPasteboard、DragDrop
│   │   │   └── UI/                 # ZoomableImageCanvas、KaTeXMarkdownView、Shared Components
│   │   ├── Features/
│   │   │   ├── Auth/               # 密码登录 + Passkey ASWebAuthenticationSession + 服务器设置
│   │   │   ├── Timer/              # Today、Sprint20、Trends、Sessions、Detail、Issues、Search
│   │   │   ├── Practice/           # PracticeList、QuestionWorkspace、FullscreenReader、SpecialPractice、Preview
│   │   │   ├── Analytics/          # ProgressTrends、Heatmaps、Activity、Diagnostics、Feel、Insight
│   │   │   ├── EI/                 # 5科严选、SignalFormulas、Cockpit、PdfPageStatus
│   │   │   ├── Papers/             # PapersList、PaperNew、PaperExam、PaperReview(AI Grading Editor/Self/All)
│   │   │   └── Settings/           # PreferencesSync、Org(Tags/Presets)、Security、Invites、Tokens、Cache
│   │   └── Resources/              # Assets.xcassets、Info.plist、精简离线 KaTeX 模板
│   └── LearningOSTests/            # Swift XCTest（APIClient、SQLite、Outbox、WallTimer、ImageStitcher）
└── .github/workflows/
    └── ios-ipa.yml                 # macOS Runner: XcodeGen → XCTest → Unsigned Release Archive → IPA 校验与产物上传
```

---

## 7. 分阶段实施与验证计划

为保证质量可控且每一步都可独立验证，将按以下顺序连续推进（**不直接修改生产 47 服务器，等你最终验收后再按发布规范部署**）：

1. **阶段 1：后端最小兼容改造与验证**
   - 实现 `MobileAuthToken` 迁移、`MobileTokenAuthentication`、`/api/mobile/auth/*`、`/api/mobile/bootstrap/`、`X-Learning-Workspace` 支持、防重幂等头。
   - 运行定向 Django 测试（账号隔离、Token 生命周期、Bearer 访问 `DrillAssetView` ETag 304、Drill/EI 工作区切换、现有 Web Cookie/CSRF 回归），目标 ≤60 秒完成。
2. **阶段 2：iOS 工程骨架、离线存储引擎与 CI 流水线**
   - 搭建 `ios/project.yml`、`.github/workflows/ios-ipa.yml`、`APIClient`、`KeychainStore`、`SQLiteStore`、`MediaDiskCache`、`OfflineOutbox + SyncEngine`、`WallTimerEngine`、`ImageStitcher`、`KaTeXMarkdownView` 与基础认证界面。
3. **阶段 3：Timer 全功能原生视图**
   - Today（含 20 天冲刺、4 级任务预设、暂停/继续、完成弹窗）、Heatmap + 24h 时间轴、Swift Charts Trends、Sessions 列表/详情/分享、Issues、Global Search、Settings 全部 10 个分组 + 离线缓存管理。
4. **阶段 4：Drill & EI 核心刷题引擎**
   - Practice 队列与筛选预设、QuestionWorkspace（iPad Split/Inspector + iPhone 自适应）、FullscreenReader（缩放 + 1×–8× 拼接复制 + 拖拽 + 键盘快捷键 + `wall_v1` 计时 + 诊断/笔记/复习计划/原卷定位/相似题/勘误/StudyTimerGuard）、Special Practice（含一键离线缓存）、Collection Preview（50 条分块虚拟滚动）。
5. **阶段 5：Drill & EI 全量分析、EI 专属模块与考试批阅**
   - Progress & Practice Trends、Heatmaps & Selected/Core Heatmaps & Activity、EI 5 科严选 / Signal Formulas / EI Cockpit / PDF 页码批量录入、Diagnostics & Remediation Queue、Papers（新建/运行/答案锁/换题/PDF）与 PaperReview（AI 批阅 5 字段编辑 / 自评 / 整卷回顾）、Collections / Feel / Insight / Errata。
6. **阶段 6：XCTest 编写与 GitHub Actions 真机级编译打包验证**
   - 补全 Swift 单元测试；推送分支触发 GitHub Actions `macos-latest`，通过 `xcodebuild test` + `Unsigned Release IPA` 构建与产物完整性检查（解压校验、`Info.plist`、二进制架构、IPA 体积验证）。

---

## 待你确认的关键细节（已确认并更新）

1. **主库访问与分享域名分离**：默认服务器主库地址为 **`https://47.95.10.128`**（HTTPS-IP 直连，通过 `X-Learning-Workspace: drill | ei` 切换工作区）；所有公开分享链接（Timer Session 分享、单题/试卷分享、AI 学习分享）强制生成规范域名（`https://timer.ehzsy.site` / `https://drill.ehzsy.site` / `https://ei.ehzsy.site`）。
2. **Apple Pencil 定制手写与本地草稿（接近 GoodNotes 核心体验）**：
   - 基于原生 **PencilKit（120Hz ProMotion 极低延迟、压感/倾角/笔锋、防误触、套索、像素/笔画橡皮、撤销重做）** + **Apple Pencil 2 双击 / Apple Pencil Pro 轻捏（Squeeze）与悬停（Hover）交互** 深度定制：
     - **模式 A：题目原图叠加批注层**（与缩放画布坐标锁定，可一键隐藏/显示笔迹方便二刷，手写笔写字、单指平移、双指捏合缩放）。
     - **模式 B：独立多页演算草稿纸**（支持空白 / 横线 / 数学方格 / 点阵 4 种纸张模板，iPad 横屏可与题干左右分屏演算，支持导出「原题 + 手写草稿」合并长图）。
     - **常用笔预设快捷浮条**：黑细推导笔、蓝中批注笔、红笔订正、荧光笔、橡皮、套索一键切换。
     - **全本地按需持久化 + iCloud Drive 双模跨设备同步**：未打开过的题目绝不预加载；一旦打开并书写，题图、状态、笔记与所有手写 `PKDrawing` 草稿及纸张配置（`meta.json`）均落盘本地并自动同步至 iCloud Drive：
       - **模式 1（原生容器）**：内置 `LearningOS.entitlements`（`iCloud.site.ehzsy.learningos`）与公开 `NSUbiquitousContainers`，付费证书或支持 iCloud 权限签名时直接出现于「文件 App → iCloud Drive → Learning OS → Drafts」。
       - **模式 2（侧载通用目录绑定）**：针对免费侧载自签会剥离 iCloud entitlement 的限制，在设置页提供系统 `.fileImporter` 绑定任意 iCloud Drive 文件夹（Security-Scoped Bookmark + `NSFileCoordinator` 双向时间戳同步），实现 iPad / iPhone 无门槛跨设备草稿同步；路径键剥离服务器 IP/域名，切换主库地址不丢草稿。
3. **系统版本与兼容策略**：面向 **iOS / iPadOS 26** 体验优化（含 Liquid Glass 材质与 Pencil Pro 交互的 `#available(iOS 26, *)` 渐进增强），工程最低部署目标兼容 iOS 18.0 以确保 GitHub Actions 任意最新 Xcode Runner 稳定编译打包。
4. **开发与提交节奏**：在 `/home/eh/learning-os-preview` 新建本地分支 `feat/ios-native-app` 推进；过程中发现后端/现有代码的潜在 Bug 一并修复并补充测试，仅做本地提交，暂不推送远端、不触碰生产服务器。
