# 最近开发与发布记录

时区Asia/Shanghai。此文件记录实际结果，不覆盖Master原需求矩阵。生产应用版本与后续仅文档提交分开记；文档更新不需要重启服务。

## 2026-11-26：Timer最后20天冲刺目标

- `442bf95`及发布前补修`3ac8aac`、`92bf8de`已提交；47于00:53:30运行`time-tracker-ha:20261126-timer-sprint-92bf8de`，healthy及HTTPS200，账号eh已启用。
- 每日681净分钟：数学300、892专业课240、英语111、政治30；四科及今日总目标、20天累计227小时进度条。作文/错题订正额外计时，超额不跨科抵扣；暂停不计时，冲刺模式短任务和超12小时均保留。
- tracker0023仅增加暂停JSON列；不修改题库/原学习记录。16个任务预设幂等创建，现有任务保留。相关前端37项、后端31个不同用例通过，双前端类型/构建及四种视口、暗色、暂停继续检查通过；实体Safari/PWA未测。
- 用户/学习数据备份校验通过、旧镜像及暂停感知兼容回退保留。期间Docker控制面卡死并发生Snap版本切换，按此前维护授权恢复，短暂502后旧版先恢复再发布。发布切换21秒；现场限制与回滚注意事项见[记录](timer-sprint-20261126/README.md)。

## 2026-11-14：全端题型与勾选记忆

- `51fb07d` / `b496ae2` 已推送，最终于21:28:08部署47，`time-tracker-ha:20261114-browse-sync-b496ae2` healthy，HTTPS200/queue成功。
- 小题等题型、Practice常用筛选、分色/原题标签复用账号同步；取消也记住，首次升级采纳已有选择，显式URL/做题返回上下文优先。无迁移、无题库或学习语义改动。
- 相关89个前端用例累计通过，最后41+6项定向重跑；后端偏好29项，双前端类型/构建通过。实际本地及生产双浏览器都证明小题/勾选恢复、首个列表仅1请求；实体Safari/PWA未测。
- 4秒并行用户备份；保留93c418e回滚，47约9.1GiB可用。构建前类型/夹具修复、首次继承补充及基镜像标签返工如实记录。[完整证据、时间、文件与回滚](browse-sync-20261114/README.md)。

## 2026-11-14：作答前学习计时提醒

- `93c418e` 已推送并于20:04:22部署47，镜像 `time-tracker-ha:20261114-study-timer-93c418e` healthy，HTTPS200/queue成功。
- Mastered/Needs review 提交检查数学（Drill）/专业课（EI）全局学习计时；账号设置支持提醒/自动开始/关闭，弹窗可不再提醒；不自动结束其他科目、不补记过去用时，不改原单题计时、诊断、Note或作答协议。
- 70项前端、40项后端相关测试及双前端类型/构建通过；本地手机/EI和iPad全屏/Drill，真实生产全屏弹窗与取消路径通过。实体Safari/PWA未测。
- 无迁移，无题库变更；用户学习备份并行6秒，生产镜像175秒/切换23秒，从接手到健康21分56秒；旧811d82b与回滚脚本保留。[需求、文件、截图、时刻与回滚](study-timer-20261114/README.md)。

## 2026-11-14：数据库访问路径与详情查询

- 最终`811d82b`已推送并上线47，01:23:26 healthy/登录200/queue成功；0041索引迁移已执行。新增96KiB最新作答覆盖索引，删除640KiB精确重复题目排序索引，净减544KiB；47仍余约9.4GiB。
- 详情复用已读UserState，保留原计数方式；先试的关联计数改写因ORM开销撤回。新旧同快照5路JSON一致，43相关测试及迁移正反向通过。
- 三类详情同快照交替小样本约3%–4%改善；跨时段结果波动，未宣称普通详情/热图稳定提升。无题库/学习行重写，无前端或统计口径改动。
- 旧19ef771应用/用户学习备份保留，应用与索引组合回退入口就绪。[计划、实测、迁移、磁盘及回滚](query-optimization-20261114/README.md)。

## 2026-11-14：优秀网站研究与共享控件细修

- `19ef771`已推送并上线47：实读Linear官方2026改版、Vercel/Geist规范与Next DevTools源码、GitHub Primer源码；不将私有产品代码当公开源码。
- 触屏弹层不自动聚焦编辑框，异步取消与焦点恢复，菜单长标签/勾选/禁用，中性导航焦点、单语言分组，Practice预览/页码复用主题控件。未改后端/题库/学习语义，无迁移。
- 40相关用例+双前端构建36.82秒；8组实际视口/主题及长文本、Question变宽检查通过。00:55:35生产healthy、登录200、queue成功，四项入口JS/CSS线上SHA相同。
- 用户备份2秒/968KiB，保留0d23177应用回滚；生产镜像构建108秒、切换26秒。实体Safari/PWA未实测。
- [研究来源、文件映射、前后截图、阶段时间及回滚](reference-ui-20261114/README.md)。

## 2026-11-13：做题序列滚动预览、状态色与进入复制

- `44a8603`已上线：Question首项滚动预览、按原Next四模式顺序、原题返回、红黄绿灰状态。
- `0d23177`随后上线：站内从外部进入Question也启动现有自动复制，倍率/开关账号偏好不变，Next不重复。
- 24独立PG用例、两批前端相关测试与真实PNG操作链通过；生产4种导航Next对照通过。系统剪贴板/实体Safari权限仍需实机验证。
- [契约、测试、截图、计时和两级回滚](question-scroll-entry-copy/README.md)。

## 2026-11-13：Practice页码键盘误弹

- `834798e`已上线：非用户编辑时页码输入只读，主动点框/按键解锁；有效跳页后blur。
- 7相关测试、Drill构建及两工作区触控浏览器路径通过，线上JS SHA一致。无迁移；旧5a555f2回滚保留。
- [验证、计时、证据与回滚](page-keyboard-fix/README.md)。

## 2026-11-13：竖屏顶部/侧栏高亮/小猫

- `5a555f2`已上线：竖屏单行导航、压紧元信息和工具；WebKit点击高亮透明，键盘焦点保留；仓库小猫降到48px/814B、显示24px，共享侧栏恢复。
- 双前端构建约36秒，本地390/820/1180与鼠标/Tab检查通过，无迁移；上线墙钟406秒，镜像打包明显慢于前轮。保留9cfe91f回滚及新用户备份。
- [截图、阶段计时、生产CSS校验与回滚](portrait-header-fix/README.md)。实体Safari/PWA未测。

## 2026-11-13：暗色文字题干与答案

- `9cfe91f`修复共享Markdown正文/标题/公式硬编码黑色；文字容器改为主题Token，扫描图不变。
- 47已上线、healthy；从开始至健康194秒，Drill构建约16秒，用户备份并行3秒，无迁移。
- [深浅色截图、颜色断言、CSS线上SHA与回滚](markdown-theme-fix/README.md)。

## 2026-11-13：快速布局修复与预览拖动

- `9153f5e`：热图标题入口、导航中性焦点、紧凑日期/搜索/诊断、预览最终视口调度；`7cec16c`：紧凑诊断父组全宽。最终03:30:42生产healthy，回滚735a2a7保留。
- 首次上线6分21秒，最终9分05秒；相关自动化gate43.57秒，备份并行2秒/959KiB，无题库导出、无迁移。补修额外构建与浏览器检查如实单独计时。
- 线上5847题100步位置变化，最终批次1请求，停止到题图239.3ms（单样本）；实体Safari/PWA未测。
- [完整阶段计时、变更与回滚](quick-ui-20261113/README.md)。

## 2026-11-13：题单全局预览 / Practice分页

- 分支 `feat/collection-preview`；`ffdbb71`完整实现，`735a2a7`初始宽度恢复修复；GitHub已推送。
- 47生产03:02:18切换 `time-tracker-ha:20261113-preview-735a2a7`，healthy，queue成功。
- 统一当前筛选题单、50条认证投影、双向虚拟窗口/图片管线、238题导航返回、分页总数/跳页/不置顶；Drill/EI与各实际列表入口。
- 0040仅增宽临时handoff路径，学习数据/题库不变；47和98学习代理有限响应buffer升级。
- 前端398+最终局部26、后端PG617通过；真实图片2000收藏窗口及生产Drill/EI链路通过。
- 生产预览P95约193–204ms；详情P95退化至278ms需后续定位。实体Safari/PWA、原生图片内存、域名Cloudflare403保持开放。
- 回滚保留89d52bd，备份 `round2-preview-20261113`。[报告/证据/命令](collection-preview/DELIVERY.md)。
- 用户要求的[耗时复盘](engineering/2026-11-13-preview-postmortem.md)与[后续敏捷规范](../.codex/DEVELOPMENT_WORKFLOW.md)已写入项目。

## 2026-11-13：复制题图倍数

- `89d52bd`：1×/2×/3×/4×及自定义1–8倍，账号预设同步，手动与自动复制及PNG退路复用；不增加原图真实细节，不改题库分辨率。
- `0865665`：记录上线验证和回滚。此前生产版本89d52bd现保留为本次回滚镜像。
- [详细记录](image-copy-scale/README.md)。原生Safari粘贴到目标App的尺寸仍需实机验证。

## 2026-11-12：Round2可靠性 / 偏好同步

- `999b190`核心回归与账号偏好；`15d3c42`首屏账号外观；`2951e54`热图gzip；`46e9d81`学习目标与离线偏好升级。
- 设置长URI/分类定位、侧栏折叠/自定义、字体大小、搜索打开题目、旧热图风格、CAS多设备偏好同步；保留学习业务语义。
- 前期9df573e→46e9d81搜索详情P50约4473→94ms；热图压缩改善传输但SQL/普通详情/图片不全面改善。
- [Round2完整报告](round2/RELEASE_REPORT.md)、Master§32记录真实测量与未关闭实机项，禁止把阶段数值当作新版本复测。

## 维护约定

每轮追加日期、code SHA、生产tag、最小验证结果、备份/回滚引用与未关闭项。不复制私有身份、Cookie、密钥、环境文件或完整生产配置。后续从未关闭项继续，不重复已完成的整站研究。

## 2026-11-21：数学二专注训练

- 核心 `36efc8f`，将旧组卷替换为 3h22/4h33 固定题单，原图、随时看答案、单题/全屏、备注恢复、标准练习同序跳转、域名聚合分享、A4原图PDF。
- 0042仅版本化模板数据迁移；授权清理的旧试卷仅主键7、105，留单独可恢复fixture及用户备份。不删题库或学习数据。
- 原组卷34、新训练/内容分享10、共用阅读器/导航17通过，Drill类型/构建通过；本地iPad横屏/手机尺寸真实图片链路通过，实体Safari/PWA未测。
- 上线镜像、健康、清理结果和精确回滚入口见 [本轮报告](focus-training-20261121/README.md)，以报告最终追加结果为准。

## 2026-11-21：Apple PWA Note 键盘偏移

- `92822b1`：Apple横屏做题分栏跟随VisualViewport，键盘弹出/Enter平移不再仅依赖100dvh；保留Note换行与保存，不拦截输入。
- 3局部测试、Drill类型/构建、本地QuestionView模拟键盘、生产资源hash/健康通过；实体Safari/PWA待确认，手机/竖屏保留正常滚动。
- 镜像、备份、15秒切换、回滚与真实校验范围：[记录](pwa-keyboard-20261121/README.md)。

## 2026-11-21—22：Drill/EI考试换题与EI复核卷

- `537d80f` 已推送并上线，生产 `time-tracker-ha:20261121-exam-replace-537d80f` healthy；切换20:50:03–20:50:31（28秒）。0045只新增组卷筛选JSON，保留92822b1镜像和可执行回滚脚本。
- 换题保持科目、题型、分值和原筛选，锁定并发、旧UUID/备注拒绝；分享固定卷禁止改题。21后端（2.670秒）、4前端、类型与构建（Vite7.01秒）通过。
- EI复核版`f2ab8798-0526-4a18-89af-802af6e664ae`：真实API换12题，固定30题150分；原卷已有训练状态完整保留。考纲180分钟/五科约各20%；30题是自定训练配置，不冒充官方数量。
- 勘误64–92共29项，28修复，#90源PDF自身缺图保持open、复核卷已换出。原图和旧revision保留，3项题型通过审计API更正；各批Attempt/UserState数量不变。
- 用户备份691KiB+schema177KiB，受影响原图单独备份；47剩11GiB。三批内容及额外分类/裁图回滚均完成生产只读验证。未重置学习数据。
- 实际域名分享200、30单题链接、默认答案折叠；390 Light / 1180 Dark Chromium截图与题图decode通过，无水平溢出。实体iPadSafari/PWA不宣称已测。
- 续做03:57:45开始，跨夜暂停不计为连续开发；本轮未开Subagent；最终文档提交不重复部署。[交付链接、逐题替换、勘误、时刻与回滚](exam-reviewed-20261122/README.md)。

## 2026-11-24：892首次模拟批阅记录与五科薄弱点

- `5dc4bca`上线，15:37:46–15:38:16切换30秒，镜像`time-tracker-ha:20261124-exam-grading-5dc4bca` healthy；复用用户/schema/配置备份，旧537d80f镜像回滚，无迁移/题库改动。
- 原记录148/30题准确映射；实际估分76.5（用户Q5改判后等权89.5、选择80%），12正确/3错误/8部分/7未完成；18题待复习短Note。6状态新增、12状态更新，1条用户明确授权的Q5掌握动作；不重复30条Practice历史，不造逐题用时或学习Session。
- Markdown阅读、总分与五科图、逐题批阅、Practice及返回、已完成卷分数与批阅入口；五科漏洞文本与Agent组卷/纸笔批阅规范入库/入仓库，无前端AI出卷。
- 6后端（0.253秒）、2前端、类型/构建（Vite6.98秒）通过；真实线上390浅色/1180深色登录路径通过。相同输入重放unchanged；50行数据回滚只读校验通过，临时验证Session删除。Safari/PWA实机未测。
- 第5题源图无效死端支持用户改判，多解不作为个人漏洞；第25题带宽/波形口径区别、第9/27考纲范围不确定及没有本次手写原图均明确保存。详细分科得分、修改文件、计数、证据与回滚：[报告](exam-grading-20261124/README.md)。

## 2026-11-24：考试批阅跳转与整卷回顾补修

- `f946134`上线，保留5dc4bca应用回滚与独立用户备份；只改前端，无成绩/学习数据重写。
- 修复review查询被Router滚顶，实际批阅区等待Markdown渲染完成后定位；列表和成绩页“整卷回顾”明确进入mode=all，完整30题可读、可回单题与Practice。
- 3相关前端用例、类型与构建通过；线上390/1180实际点击/刷新/整卷双入口/整卷回单题均通过，内容距顶约64px。首次候选漏异步Markdown布局、线上刷新探针发现后补发；今后导航验收包括真实内容坐标，不只URL/文本。详见[本轮追加](exam-grading-20261124/README.md)。

## 2026-11-24：批阅表编辑与分数样式

- `691cdc4`上线，`time-tracker-ha:20261124-exam-grading-editor-691cdc4` healthy；无迁移，保留f946134回滚和用户备份。
- 逐题原题/答案自动展开，五项批阅表支持编辑/保存/取消与未保存提醒；私有字段级expected防覆盖、edit_history审计，原题/标准答案/分数不被此接口修改。
- 下方本题得分及考试各处得分统一红色黑体800字重“得分/满分”，兼容深浅、自评不变业务动作。
- 5后端/6前端、类型/构建通过；线上390浅色/1180深色图片/编辑取消/CSRF无变更保存/切题展开/样式通过，真实编辑事务回滚验证成功。原76.5与学习数据保留，实体Safari未测。[报告](exam-grading-20261124/README.md)。

## 2026-11-24：桌面做题快捷键与考试答案锁

- `0c3044d`已发布，生产 healthy；←/→、F/N/M/Q/U/A/P/X 复用 Practice 动作，输入框与中文输入法不误触。
- 考试与批阅按本卷顺序导航；按用户补充，M/N 写 Practice 状态但不改考试分数，U 按 attempt ID 安全撤销，显式不累计单题用时。考试未结束禁止 A，私有接口不返回答案图；结束确认后解锁。
- 14前端/11后端、最终类型/构建通过；线上隔离账号完成快捷键闭环，清理所有测试账号/试卷/会话，原卷数据保留。
- 无迁移，用户备份724KiB，保留691cdc4回滚；[键位、文件映射、时间与验收](study-shortcuts-20261124/README.md)。

- 同轮键位语义修正 `46d1059`：P/X 均双向切换全屏，A 循环原题/答案；9用例及构建通过，保留0c3044d应用回滚，无后端或迁移。
- 最终补修fb5bd35排队close竞态、34e10c8批阅F状态可见性：当前题与全屏显示收藏状态、缓存同步；21:12:27最终healthy。线上三页面P/P/X/X与A/A、F切换、未结束拦截通过；保留0c3044d配置回滚。

## 2026-11-25：Agent 专练模式与纠错复盘

- ef0a225已上线，Drill/EI侧栏新增专练模式；固定私有题单由Agent CLI幂等推送，直接复用Practice/顺序导航/预览，不混入考试，不产生虚构作答。
- 7前端/4相关后端及两前端构建通过；线上两工作区桌面/手机闭环通过，已清理临时测试账号/题单。无Schema迁移，保留34e10c8回滚。
- 新用户复盘写入原卷148的post_review及五科weaknesses；原76.5估分、逐题得分和作答次数不变，66题仅是建议。事务和重复执行验证通过。
- [文件、截图、推送说明、计时和回滚](special-practice-20261125/README.md)。

## 2026-11-25：首轮复盘八模块专练选题推送

- 已向真实账号EI专练推送57题，固定156 / `59cfd094-f5b6-4e46-b400-b020fc56ba43`；场效应管合适题仅6/15，明确缺9题，其他模块按原数量。人工核对题干/答案贴图，排除配对和裁切缺陷并登记5条勘误。
- 生产验证固定顺序、50+7预览、定位邻居、幂等及账号隔离；原148考试、用户作答/状态/计时前后摘要一致。无迁移、代码部署或服务重启。
- [清单、练法、验证边界及回滚](special-practice-20261125/first-review-set/README.md)。

## 2026-11-25：专练题单分享

- `fc6b7f6`上线：每份Drill/EI专练可复制整单域名分享链接，复用现有整卷HTML/Markdown及题答贴图，使用实际题单标题，不泄露学习记录。无迁移。
- 3项前端/4项后端、类型及构建通过；生产1180/390真实点击复制、匿名57题HTML/Markdown200。保留旧镜像及用户数据备份。[发布与回滚](special-practice-20261125/sharing/README.md)。

## 2026-11-25：专练进入Practice与全屏的题号

- `762a24a`最终上线：复用题单located.index与count，普通标题、全屏题目/答案均显示专练序号；手机补紧凑编号行。无新API/迁移，不改业务动作。
- 19相关测试、类型及构建通过；Drill/EI桌面、iPad尺寸及最终手机编号导航/刷新路径通过，QA账号已清理。保留旧分享版本及用户数据备份。[实际迭代、截图、用时及回滚](special-practice-20261125/numbering/README.md)。

## 2026-11-25：全屏收藏/掌握/待复习与快捷键反馈

- `d961105`已上线：F收藏确认，N/M明确短提示；全屏成功反馈改中性浮层1200ms，淡入100/淡出160ms，键帽与按钮轻反馈420ms。错误和计时恢复保留，不改考试答案锁。
- 37相关测试、类型及构建通过；生产1180浅色/390暗色F/N/M真实保存与提示消失通过，无题图位移。隔离QA数据清理，保留旧镜像与用户备份。[发布、截图与回滚](shortcut-feedback-20261125/README.md)。

## 2026-11-26：第二轮24题冲刺专练

- 已创建160 / `97d06798-cb87-4304-a1f2-79d067b66670`，题名“892 第二轮漏洞修补 · 知识复测与新考点覆盖”。20必做+4选做末置，严格引用原156卷指定24题，无重复。
- 实图核对纠正原15/16说明次序、原22与受控源范围；相同原Question/Revision，原卷/题库/已有学习记录摘要不变。预览与幂等验证通过，无代码发布或迁移。
- [题号映射、访问链接、验证与回滚](special-practice-20261125/second-review-20261126/README.md)。

## 2026-11-26：全屏计时器

- `84dd476`已上线：Drill/EI全屏显示本题用时，考试全屏显示剩余时间；复用现有计时，不重置、不改变答案限制。
- 15相关测试、Drill类型/构建通过；生产手机/iPad尺寸、计时跳动、关闭重开保留时间验证通过。临时账号清理，用户备份及旧f86ce04回滚保留，无迁移。[记录](fullscreen-timer-20261126/README.md)。

## 2026-11-26：Practice切后台用时少计

- 用户确认按开始到提交计时，超过30分钟不计本次用时、保留作答。22381ca于10:45:38上线，镜像healthy、HTTPS200。
- 新客户端wall_v1由服务端核算，普通/全屏统一，保留所有权和幂等；不改已完成历史、Timer净目标或考试倒计时。
- 前端30项、后端31项通过，Drill类型/构建通过。生产Drill/EI和实际渲染冻结16.2秒检查通过；独立QA清理，备份及84dd476回滚保留。见[记录](practice-wall-time-20261126/README.md)。

## 2026-11-26：数学严选题总体及章节数量/百分比

- `0fd3e2b`已上线：顶部和章节统一已做、已掌握、未做、待复习的数量/总量与占比，响应式紧凑显示，无新API或迁移。
- 18相关测试、Drill类型/构建及生产390/820/1180视口通过；原22381ca镜像与用户数据备份保留。[验证及回滚](heatmap-counts-20261126/README.md)。

## 2026-11-29：原生 iPadOS/iOS 工程、双模 iCloud 草稿与移动端兼容后端上线

- 分支 `feat/ios-native-app`（核心后端 `a633005`、原生工程 `1744d14`、双模 iCloud Drive 草稿同步 `4645633`、CI 触发与 iCloud 同步脚本 `7cc19af`）。
- 47 生产于 12:22:57–12:23:10（13 秒）切换不可变薄叠加镜像 `time-tracker-ha:20261129-ios-mobile-api-7cc19af`，healthy；纯增量迁移 `tracker.0024_mobile_auth`（`MobileAuthToken`、`MobileAuthHandoff`）应用 OK，不修改题库或既有学习数据。
- 后端验证：Django 62/62 通过（含 4 项移动端认证/工作区头/ETag 304/域名分享/幂等防重新用例与 58 项既有回归）。生产真实 HTTPS-IP（`https://47.95.10.128`）隔离 QA 闭环通过：密码登录签发 Bearer Token、`/api/mobile/bootstrap/` 200、单地址通过 `X-Learning-Workspace` 准确返回 Drill 5847 题与 EI 2830 题、分享域名规范输出 `timer/drill/ei.ehzsy.site`、登出吊销 204，临时 QA 账号已清理；Web `/accounts/login/` 200、匿名 API 保持 403、search-queue 正常 active，磁盘余 11GiB。
- 原生 IPA：GitHub Actions `macos-latest` Run `46223636268`（7m29s）一次性通过 `XcodeGen`、`xcodebuild test` 与未签名 Release IPA 校验，已上传至 iCloud Drive `Apple:LearningOS-IPA/LearningOS-v1.0.0-unsigned.ipa`（1.57 MiB，含 `.sha256`）。iPadOS/iOS 26 实机安装与 Apple Pencil Pro 压感/轻捏待实机实测。
- 备份与回滚：已校验用户/学习/Schema 备份位于 `/var/snap/docker/common/time-tracker-ha/backups/ios-mobile-api-20261129`（6.9M，`verify-exit.txt=0`）；旧镜像 `time-tracker-ha:20261126-wall-timer-stale-reset-e3e7630` 保留，可执行回滚脚本 `sh /var/snap/docker/common/time-tracker-ha/releases/ios-mobile-api-7cc19af/rollback.sh`（`sh -n` 通过，只切应用不反向 drop 表）。施工文档：[ios-native-plan-20261129.md](ios-native-plan-20261129.md)。


## 2026-12-01：iOS 草稿浏览与严选分组缓存（Codex）

- 独立分支 `codex-agent-do` 从 Gemini `cc5ba3c` / v1.0.18 创建；`feat/ios-native-app` 保留在原提交。仅改 iOS 和其构建配置，无后端、题库、账号或学习数据迁移。
- 本地缓存管理 → 手写草稿：按当前账号和数学/892 工作区匹配，题号/书名搜索，点开只读预览题面笔迹与各页草稿纸，再进入原题继续书写；逐题删除增加确认。已有全屏画布与保存逻辑沿用 Gemini 版本。
- 离线缓存 → 严选分组：数学严选、892 核心严选、五科严选；按真实 API 分组勾选，合并 UUID 去重，精确下载所选题目与可选答案图片，空选择不回退整库。复用进度、取消及增量补全。
- 新增测试覆盖严选交集去重、空/失效分组、草稿账号精确隔离和工作区恢复；Linux 本机只作 diff 检查，实际 Swift 编译/模拟器测试由 GitHub Actions 执行。版本 v1.0.19 / Build 20，沿用脚本上传 `Apple:LearningOS-IPA/`，保留 v1.0.18 供回滚。iPad 实机交互待用户安装验证。
- 最终发布：功能提交 `a6f1896`，GitHub Actions [46488671289](https://github.com/zsyeh/time-tracker/actions/runs/46488671289) 一次构建通过；19 项 iOS 模拟器单测全部通过（测试执行 5.5 秒，含 macOS 编译/模拟器准备的 CI 约 7 分 30 秒，因此超过一分钟目标）。Release 归档和 IPA 校验通过。iPad/iPhone 实机触控与新页面导航待安装验证。
- 已上传 `Apple:LearningOS-IPA/LearningOS-v1.0.19-unsigned.ipa` 及 `.sha256`，从 iCloud 回读后 SHA-256、ZIP 完整性与 Info.plist 版本校验通过；版本 1.0.19 / Build 20，4,139,751 bytes，SHA-256 `18b0c1b9293cd29068387e95f3e269be2bc713543ceb7e98d130c840bb807750`。
- 回滚：原远端 `feat/ios-native-app` 仍为 `cc5ba3c`，iCloud 原 `LearningOS-v1.0.18-unsigned.ipa` 和校验文件保留。无需恢复数据库或变更学习数据。本条发布记录为文档提交，不重复构建。


## 2026-12-01：iOS v1.0.20 Agent 推送分组入口 + 题目 ID 搜索 + 后端热上线

- 分支合并与提交：`feat/ios-native-app` 先 fast-forward 合并 `codex-agent-do`（`78f4fef`，完整保留 v1.0.19 手写草稿浏览与严选分组离线缓存），随后提交功能 `00916ac`（v1.0.20 / Build 21）。
- 后端能力（无数据库迁移）：
  - `QuestionSummarySerializer` 返回数字 `id`；
  - `drill/search/{query,service,suggestions}.py` 支持按题目 ID 编号检索（`8859`、`#8859`、`id:8859`、`ID 8859`、`编号8859`），精确 ID 置顶并在联想词返回 `question_id` 直达项；
  - `drill/special_practice.py` 扩展 `/api/drill/special-practice/` 进度统计并新增 `/api/drill/special-practice/<uuid>/` 组内有序题单详情接口（严格按用户与工作区隔离）。
  - Django 本地测试 `drill.test_special_practice` + `drill.test_search` 39/39 通过（14.0s）。
- 生产发布（`47.95.10.128`）：用户/学习数据备份位于 `/var/snap/docker/common/time-tracker-ha/backups/agent-push-id-search-20261201`（`verify-exit.txt=0`）；不可变薄叠加镜像 `time-tracker-ha:20261201-agent-push-id-search-00916ac` 切换成功且 `healthy`，`/accounts/login/` 200、匿名 API 403、`time-tracker-search-queue.timer` active；生产 PostgreSQL `hybrid_v1` 实测 `8859`/`#8859`/`id:1476`/`编号1476` 检索与 3 组 Agent 推送列表/详情接口全部通过。回滚脚本：`sh /var/snap/docker/common/time-tracker-ha/releases/agent-push-id-search-00916ac/rollback.sh`（保留旧镜像 `time-tracker-ha:20261129-ios-mobile-api-7cc19af`）。
- 为用户 `eh` 推送 3 组数学线代「高次幂」专练至 Agent 推送（每组 5 题，共 15 题）：第 1 组（秩 1 与 $kE+B$ 幂零秒杀）、第 2 组（待定系数降次与数列递推）、第 3 组（不可对角化陷阱与综合降阶）。
- 原生 IPA：GitHub Actions [46626151811](https://github.com/zsyeh/time-tracker/actions/runs/46626151811) 一次编译及模拟器单测通过；`LearningOS-v1.0.20-unsigned.ipa`（4.012 MiB，SHA-256 `d020c5fca7fb0df49b78bfd12ef23e3feb831994021c39ed2d564afe639acc60`）与 `.sha256` 已上传 `Apple:LearningOS-IPA/` 并经 iCloud 回读校验（SHA-256 + `unzip -tq` 通过）。原 v1.0.19 IPA 保留。iPad/iPhone 实机交互待安装验证。


## 2026-12-02：iOS v1.0.21 修复粗铅笔书写锁死滑动、手掌误触剧烈缩放并新增全屏「锁定缩放」开关

- 功能提交：`2970172`（分支 `feat/ios-native-app`，仅改 iOS 客户端与 CI 版本，无后端或数据库变更）。
- 粗铅笔写后画布无法滑动修复：
  - `PalmAwareTouchTracker` 改为弱引用持有 `UITouch` 并增加窗口归属/阶段/TTL 过期清理与 `canvasViewDidEndUsingTool` 强制释放，防止残留触点永久锁死 `panGestureRecognizer`；
  - `GoodNotesPKCanvasView` 新增 `applyTool`、`enforceScrollAndGesturePolicy`、`handleStrokeDidBegin/End`、异常卡死 `drawingGestureRecognizer` 自愈与 `expectedCanonicalSize` `contentSize` 防塌陷守护；
  - `CustomPenPreset.makePKTool` 严格按 `PKInkingTool.InkType.validWidthRange` 钳制笔宽（`.pencil` 范围调整为 `2.4...16.0`），并优化笔刷弹窗滑块提交时机避免拖动时高频重复覆写 `canvas.tool`。
- 写字画面乱跑（手掌误触缩放）修复 + 顶栏「锁定缩放」开关：
  - `PalmAwareTouchTracker` 支持落笔时追认「先落掌后落笔」触点并立即打断进行中的掌触拖动/缩放；
  - `GoodNotesPKCanvasView` 新增仅监听 Apple Pencil 的 `UIHoverGestureRecognizer`（悬停期间禁止捏合缩放并打断误触缩放）；
  - `PalmTouchGate.shouldAllowPinch` 升级支持缩放锁定、0.55s 抬笔冷却、≥52pt 捏合掌面过滤、3+ 触点拦截与 <40pt 极近掌面接触点过滤（1 指滚动仍对正常手指完全放行）；
  - `PencilToolController` 与 `FullscreenQuestionReaderView` 新增持久化「锁定缩放」开关（全屏顶栏默认开启、支持自定义隐藏与快捷键 `L`，老用户通过一次性迁移自动露出）。
- 验证与交付：GitHub Actions [46701599166](https://github.com/zsyeh/time-tracker/actions/runs/46701599166) 一次编译及 22/22 iOS 模拟器单元测试通过（含新增 `testThickPencilToolAndZoomLockKeepCanvasScrollable` 与升级后的 `testGoodNotesCanvasScrollPhysicsAndPalmRejectionGate`）；`LearningOS-v1.0.21-unsigned.ipa`（4,214,699 bytes，版本 `1.0.21` / Build `22`，SHA-256 `c83ee904825fcb9b2aaa2ded7a1f7675a5803601cd2ff04c96158d2256e57f36`）与 `.sha256` 已上传 `Apple:LearningOS-IPA/` 并经 iCloud 回读校验（SHA-256、`unzip -tq` 与 `Info.plist` 均通过）。原 v1.0.20 IPA 保留供回滚。iPad 实机手写与粗铅笔滑动待安装验证。


## 2026-12-02：iOS v1.0.22 根治非全屏/交替缩放题面错位、笔刷调节失效与 GoodNotes 笔触/画板预设

- 功能提交：`f4396a7`、`0344736`（分支 `feat/ios-native-app`，仅改 iOS 客户端与 CI 版本，无后端或数据库变更）。
- 零漂移题面与笔迹同步：
  - 彻底移除 `GoodNotesPKCanvasView` 中易误选 `PKTiledCanvasView`（导致非全屏 `1.0×` 下题图冻结不动、笔迹单独滑动）与受 `PKCanvasAttachmentView` 残留水平偏移干扰（导致交替放大缩小题面错位 150+ px）的子视图探测逻辑；
  - `drawingToHostTransform` 改为直接读取与 Metal `PKTiledView` 严格同源的 `(-contentOffset.x, -contentOffset.y, scale = zoomScale)`（含动画态 `layer.presentation()?.bounds`），并在 `scrollViewDidEndZooming` 同步钳制水平偏移。
- 笔刷粗细调节与橡皮切换 0ms 直推生效：
  - `AnnotatedQuestionCanvas`、`GoodNotesScratchpadCanvasRepresentable` 与 `PencilCanvasRepresentable` 在 `init` 显式读取 `@Observable` 状态确保 SwiftUI 触发更新，同时在 `PencilToolController` 建立 0ms 直推同步监听与弹窗关闭重激活通道（`window?.endEditing(true)` + 重置触点状态 + 重新激活 `drawingGestureRecognizer` 与当前工具）；
  - `PenPresetEditorPopover` 恢复拖动滑块实时更新画布笔宽（不频繁落盘）、增加右上角「完成」按钮，并修复关闭弹窗误覆写「恢复默认/删除」的问题。
- GoodNotes 级压感/笔画稳定性 + 设置页画板预设：
  - 新增 `CanvasFeelSettings.swift`（`CanvasFeelConfig`、`CanvasFeelSettingsStore`、`StrokeRefinementEngine`）与 `CanvasFeelSettingsView.swift`（集成至「设置 → 画板与 Apple Pencil 手感」）；
  - 默认切回「跟手均衡」预设（冷却 `0.14s`、默认关闭悬停拦截、最小捏合指距 `0pt`），恢复丝滑跟手缩放；支持自由切换「跟手均衡 / 自由顺滑 / 严防误触」及微调滑动阻尼、允许滑动方向、最小/最大缩放比例、落笔打断开关、抬笔冷却、滑动/捏合掌触半径阈值、最小捏合指距、Apple Pencil 悬停防误触及 `zOffset` 悬停高度阈值；
  - 每支画笔预设与设置页均支持调节「压力灵敏度（0%–100%）」与 2 步宏观保角「笔画稳定性（0%–100%）」，并向后兼容旧版已保存预设 JSON。
- 验证与交付：GitHub Actions [46711725855](https://github.com/zsyeh/time-tracker/actions/runs/46711725855) 编译及 26/26 项 iOS 模拟器单元测试全绿（含新增 `testNonFullscreenOneXScrollAndAlternatingZoomZeroDrift`、`testLiveToolWidthAndEraserSyncWithoutSwiftUIUpdate`、`testStrokeRefinementPressureSensitivityAndCornerPreservingStabilization`、`testCanvasFeelSettingsPresetsAndLegacyPresetDecoding`）；`LearningOS-v1.0.22-unsigned.ipa`（4,280,032 bytes，版本 `1.0.22` / Build `23`，SHA-256 `9d20cb27f54c0931e2c73c456bf2a0beb692a284dede788150659a7b95a8d76c`）与 `.sha256` 已上传 `Apple:LearningOS-IPA/` 并经 iCloud 回读校验（SHA-256、`unzip -tq` 与 `Info.plist` 均通过）。原 v1.0.21 IPA 保留供回滚。iPad 实机交互待安装验证。


## 2026-12-02：iOS v1.0.23 修复换笔或调整粗细后第一笔写完消失

- 功能提交：`8b17aa4`（分支 `feat/ios-native-app`，仅改 iOS 客户端与 CI 版本，保留 `ios/project.yml` 已有 `SUPPORTS_MAC_DESIGNED_FOR_IPHONE_IPAD: YES` 配置，无后端或数据库变更）。
- 根因与修复：
  - `PenPresetEditorPopover` 关闭（点画布空白或点「完成」）后，约 300ms 退场动画结束触发 `.onDisappear`，重复调用 `onLiveUpdate` 与异步 `reactivateCanvasesAfterPopover()`，此时用户往往正在书写或刚落笔第一笔；
  - `GoodNotesPKCanvasView.applyTool` 原逻辑先执行 `touchTracker.clearActivePencilTouches()` 再判断 `!touchTracker.isPencilTouching(...)`，导致 `isActivelyDrawing` 为真时必触发 `drawingGestureRecognizer.isEnabled = false/true` 并覆写 `tool`，直接取消正在提交的第一笔；
  - 修复方案：`GoodNotesPKCanvasView` 新增 `isStrokeInProgress` 守护与 `toolsAreEquivalent` 语义去重，落笔/书写期间绝不覆写 `canvas.tool`、不清空活跃笔触、不重置 `drawingGestureRecognizer` 或调用 `endEditing`，若有新工具变更则延迟至 `handleStrokeDidEnd()` 落笔结束后再无缝切换；`StudyPencilToolbar` 改为在弹窗关闭瞬间同步重激活画布、`.onDisappear` 仅静默持久化，`PencilToolController.updatePreset` 仅在预设实际变化时推进 `toolRevision`，`syncToolPicker` 改为 `@MainActor` 同步执行，`panGestureRecognizer` 自愈与 `flushPendingDrawingSync` 均避开活跃笔触与静止笔尖。
- 验证与交付：GitHub Actions [46750249849](https://github.com/zsyeh/time-tracker/actions/runs/46750249849) 一次编译及 27/27 项 iOS 模拟器单元测试全绿（含新增 `testMidStrokeToolChangeAndPopoverReactivationNeverCancelActiveStroke`）；`LearningOS-v1.0.23-unsigned.ipa`（4,282,094 bytes，版本 `1.0.23` / Build `24`，SHA-256 `6a656d3f0ee5345b5bece5f31fe29f1964800a214b94def03fdf6fe1a679dd8a`）与 `.sha256` 已上传 `Apple:LearningOS-IPA/` 并经 iCloud 回读校验（SHA-256、`unzip -tq` 与 `Info.plist` 均通过）。原 v1.0.22 IPA 保留供回滚。iPad 实机手写待安装验证。


## 2026-12-03：Learning OS 全端 iPadOS 体验、手写智能图形、数据可视化与 UX 深度升级（iOS v1.0.25 + Web 热上线）

- 功能提交：`f178ca1`（Web 端 iPadOS 触控阅读器、题答分屏、暗色扫描件护眼与统计图形）、`433a3ae` + `f8444c5` + `34e7fe7`（iOS `v1.0.25` / Build `26` 全套手写/图形/iPadOS 原生交互、可视化与显式整数 X 轴刻度修复；分支 `feat/ios-native-app`，零数据库迁移、不修改题库或既有学习记录）。
- **iPadOS 原生手写与几何图形 (`ios/LearningOS/Core/Pencil/`)**：
  - 新增 `ShapeRecognitionEngine.swift`：支持自由手写停顿 0.38s「一笔成形（Hold-to-Shape）」与工具栏独立图形制图模式（自动识别/直线/箭头与冲激 $\delta(t)$/虚线/直角电路导线/矩形/圆与椭圆/三角形/二维坐标轴），内置 15°/45°/90° 角度吸附、28pt 方格吸附、实时 `shapeGhostLayer` 橡皮筋预览、三重点 B 样条锁角原生矢量 `PKStroke` 合成，以及 2 阶撤销（撤销第 1 步还原原始手写笔迹，第 2 步移除）；
  - 新增 `ScanEyeCareFilter.swift`：基于 CoreImage 智能反色 + 180° 色相回旋 + 柔光灰底（`#1C1C1E`）滤镜，兼顾夜间护眼与红/蓝彩墨保真，并显式设置 `PKCanvasView.overrideUserInterfaceStyle` 根治深色模式下白底白墨与导出隐形缺陷；支持「深色护眼纸底导出」开关；
  - 书写与 Pencil Pro 体验：新增 Apple Pencil 悬停实时笔刷/橡皮尺寸预览环（`hoverCursorLayer`）、7 重防误触门控的双指轻点撤销/三指轻点重做、`UIPencilInteraction.preferredSqueezeAction` 规范化适配与非模态快捷盘、可停靠（底/顶/左/右）且可收起为悬浮笔尖圆钮的 `StudyPencilToolbar`、以及 `v1.0.24` 静止笔触误裁/撤销栈保留/草稿页焦点隔离/820pt 规范坐标复制等 7 项边界修复；
  - 新增轻量 `DraftPresenceStore` 索引，为题单列表、Agent 推送、预览卡与 GPU 热图矩阵增加「含手写草稿」筛选与橙色角标提示，并升级 `ImageStitcher.makeQuestionDragItemProvider` 支持 iPadOS 分屏把「原题+手写批注 PNG」直接拖入 GoodNotes / 备忘录。
- **iPadOS 原生多任务、悬浮对照答案与原生矢量数据图形 (`ios/LearningOS/Core/UI/`, `Features/`)**：
  - 新增 `ReferenceAnswerPiPView.swift`：提供「悬浮小窗（可拖拽、角部自由缩放、S/M/L/胶囊收起、78% 半透明）/ 右侧 42% 分屏 / 底部展开」三态对照答案窗，具备独立缩放、`KaTeXMarkdownView` 双指捏合与自适应高度测量、以及一键「红笔订正」，全屏下看答案时题面画布与手写工具栏始终保持活跃可写；
  - 新增 `LearningGraphics.swift` 与 `ThemeSystem.swift`（`Haptics` + `.ipadHover()`）：落地 892 五科掌握度正五边形雷达图 + A/B/C/D 堆叠条（`EISpecificViews` / `PapersAndGradingViews`）、20 天冲刺 227h 净时长燃尽曲线与分科堆叠柱图（`TimerTodayView`）、交互式 `chartXSelection` 趋势浮标与科目分布环（`TimerTrendsView` / `PracticeProgressTrendsView`）、K/M/E 三环仪与可点选筛选错因帕累托图（`DiagnosticsDashboardView`）、单 Canvas GPU 刷题活跃日历（`DrillActivityView`）、热图选中缓存题图预览、`QuickQuestionScrubberBar` 快速跳题滑轨、以及全场景解耦硬件快捷键（`1-5`/`E`/`V`/`S`/`R`/`A`/`M`/`N`/`F`/`U`/`←`/`→`/`⌘Z`/`⇧⌘Z`/`Esc`/`⌘1-3`/`⌘K`/`⌘/`）与 `ShortcutCheatSheetHUD` 速查浮层；新增 `QuestionWindowTarget` 支持 iPadOS 台前调度多窗口开题与半屏自适应侧栏。
- **Web 端 iPadOS 触控、阅读器与统计图形 (`frontend/`)**：
  - `FullscreenReader.vue` / `QuestionView.vue`：新增双指捏合焦点缩放（50%–350%）、双击 100%↔200% 切换、本地持久化（`learning.reader-ui.v1`，不改账号偏好白名单）暗色扫描件三档护眼（原图/柔和纸面/深色反色）、宽屏 `>=900px` 题答左右分屏（快捷键 `S`，严格遵守考试答案锁）与内联长图适应页宽滚动切换；
  - 数据图形与触控：升级 `SprintProgressPanel.vue` 语义分科双色条与 20 天每日冲刺条、`EiCockpitView.vue` 五段堆叠条、`DiagnosticDashboardView.vue` 归一化错误占比与动态周期标题、`PaperGradingReport.vue` 得分率配色与失分徽标，以及 `pointer: coarse` 触控热区提升与 `@media (hover: hover)` 防粘滞高亮。
- **验证与双端交付**：
  - iOS 原生 IPA：GitHub Actions [46954981282](https://github.com/zsyeh/time-tracker/actions/runs/46954981282)（`34e7fe7`，7m36s）通过 `XcodeGen`、全部 iOS 18 模拟器单元测试（含新增智能图形识别与矢量合成、双/三指防误触门控、旧版手感 JSON 兼容、护眼滤镜与 Pencil Pro Squeeze 单测）与 Release 归档；`LearningOS-v1.0.25-unsigned.ipa`（4,750,179 bytes，版本 `1.0.25` / Build `26`，SHA-256 `1b9c891ad286881238aba7b407f66a3c192f5a6111fc6c45cf845149dd5f3b1d`）已上传 `Apple:LearningOS-IPA/` 并经 iCloud 回读校验（SHA-256、`unzip -tq` 与 `Info.plist` 全部通过）。原 `v1.0.24` IPA 保留供回滚。
  - Web 生产发布（`47.95.10.128`）：Vitest 全量 88/88 文件、485/485 用例通过（19.67s），Timer + Drill 双入口 `vue-tsc` 与串行 Vite 构建通过；用户/学习数据与 Schema 备份完成校验（`/var/snap/docker/common/time-tracker-ha/backups/ux-graphics-20261203/user-data.dump`，7.0M，`verify-exit.txt=0`）；不可变叠加镜像 `time-tracker-ha:20261203-ux-graphics-f8444c5` 上线且 `healthy`，`/accounts/login/` 200、匿名 API 403、`time-tracker-search-queue.timer` active，线上 `/static/app/index.html`（`3fe1b8d9...`）、`/static/drill/index.html`（`8a82d7a8...`）与新 JS 资源 HTTP 200 校验全部一致，磁盘余 11G；回滚脚本 `sh /var/snap/docker/common/time-tracker-ha/releases/ux-graphics-f8444c5/rollback.sh` 已验证可执行且保留旧镜像 `time-tracker-ha:20261201-agent-push-id-search-00916ac`。实体 iPadOS/Safari 实机交互与 Apple Pencil Pro 轻捏/悬停待安装体验验证。
