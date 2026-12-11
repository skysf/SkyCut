# 收费：体验版、导出水印、MCP 门槛，生成改用 Sky Studio 的 key

> 2026-10-26 / 27 和用户讨论拍的板。前四刀已合进 main（#254–#257，水印默认关）；第 5 刀拆成两步照 Sky Studio 定稿的接口做：5a（账号，只读不拦，#261）、
> 5b（照开关拦，#263）都合进去了，5b 合进去时先关着，**2026-10-28 接口上线、用户给自己开了正式版、测试版对着真服务器回归之后打开**
> （`SkyCutGates.enforcedByDefault = true`）；第 6、7 刀照 Sky Studio main 5c8d6a0d 冻结的合同做。做到哪以合进 main 的 PR 和之后的实施报告为准。接口合同在 Sky Studio 仓库的 `docs/agents/skycut-api.md`。
> 真 Codex 连 SkyCut 的冒烟见 [报告](../reports/2026-10-26-codex-client-smoke.md)。
> 2026-11-05 / 06 加了「自助购买 Pro」一节（第 21–38 条：套餐与台数、税和宽限、到期提醒、结账语言与付款方式分流、拒付和商务客户、购买页按语言显示价格与切换未付结账）。
> SkyCut 客户端 #319、#321、#322、#323 已合进 main（授权刷新、读新字段和购买链接、第 3 台 Mac 的提示、快到期和宽限提醒）；
> **2026-11-06 已上线**：Sky Studio PR #238（main `42c39f34`）已发布至 6 个正式域名，购买页为 `https://skystudioai.com/app/skycut/pro`；
> SkyCut 官网 PR #325（main `81b6ca8`）的价格与购买入口也已发布。用户已拍板发版，**SkyCut 0.18.59 已于 2026-11-06 发布**，同日又发布 0.18.60（DMG 安装引导背景）和 0.18.61（录屏修复）；本机正式版与测试版已于 11-06 更新到 0.18.61。上线与验收记录见下文。
> **第 34 条的积分包调整与第 37、38 条已于 2026-11-06 上线**：积分包恢复单按钮入口、购买页按语言定价、未付结账可直接切换方案，见 Sky Studio PR #239。
> **2026-12-11: AI editing works on every plan, and there is no SkyCut trial** (items 39–45, "AI editing for everyone" below). They
> supersede item 4's "MCP is the paid core", item 5's `mcp` switch, items 6 and 20 (the trial), item 18's sentence for an AI that was
> refused, and item 26's "AI editing turns off".

## 背景

- 有一个 B 端客户想买 SkyCut、先要一个体验版；他用 Codex。
- 用户的判断：能选的剪辑软件太多，SkyCut 值钱的是 **MCP**（让 Claude / Codex 剪片）和**通过 MCP 直接调 Sky Studio 生成图片和视频**。
- 现状：仓库公开、AGPL（为了 GitHub 的免费 CI）；没有任何授权或限制；生成走用户自己填的 fal Key（[fal.ai 生成](../architecture/fal-generation.md)）；
  发布用的是自签名证书（[签名与系统权限](../architecture/code-signing-and-permissions.md)），外面的人第一次打开会被系统拦下。
- Sky Studio（skystudioai.com）和 SkyCut 是同一个人的产品：它的 Supabase 已经被四个 App 共用（Linguist 花的就是同一个积分钱包），
  网关（api.skystudioai.com）已经有 `sk-` 开头的 API key（`api_keys` 表、建 / 列 / 作废、限频）。

## 拍过的板

| # | 问题 | 定了什么 | 为什么 |
| --- | --- | --- | --- |
| 1 | 卖什么 | **软件授权和 Sky Studio 的积分都卖**（用户定） | 积分在服务器上，改代码也拿不走；授权是对软件本身的付费 |
| 2 | B 端怎么收 | **学电商 ERP**：席位（一把 key 一个）+ 积分 + 开通服务（配好品牌的剪辑风格、字幕样式，教怎么让 AI 剪）+ 年付。前两三个客户单独报价、后台手动开通，自助购买以后再做（用户：可以学 ERP） | B 端比的是剪辑师的工资和出片速度，还要合同、发票、培训，不该按 C 端几百块一年的订阅收。**不按导出次数收**：SkyCut 在本机跑，数导出要每次上报、也容易造假 |
| 3 | 仓库公开还是私有 | **现在公开；以后转私有，什么时候转用户定** | 公开仓库的 CI 免费：2026-09-26 到 10-18 跑了 500 次、约 1 万分钟 macOS，私有要 600–700 美元。仓库公开时 App 里的任何限制都只拦得住老实人（自己编一份就能去掉）；转私有只保护之后的代码，已经发出去的 AGPL 版本收不回 |
| 4 | 体验版限什么 | **不限分辨率；没付费的导出带水印；MCP 是付费的核心，体验期能用**（用户定）. *2026-12-11: MCP is free on every plan (item 39); the watermark stays the free plan's mark* | 只限 480p 拦不住（用户：现在 AI upscale 能直接从 480p 拉到 1080p 以上），用户的客户也不在乎 4K。体验版要让人看清成片好坏、试到 AI 剪片，又不能直接拿去交付 |
| 5 | 规则写在哪 | **服务器下发一组开关**（`mcp`：能不能用 MCP；`watermark`：导出加不加水印），SkyCut 只照着做，不写死天数和规则（用户：选再灵活的那种）. *2026-12-11: SkyCut no longer reads `mcp` (item 39); `watermark` and `recipes` are still the server's* | 给某个客户「能用 MCP 但还带水印」这种组合、改主意，都不用发新版。附赠积分先不做：Sky Studio 新账号本来就送 30 积分 |
| 6 | 体验多久 | **默认 7 天**，从这个账号第一次用 SkyCut 查授权算起；后台能改默认，**改默认不影响已经开始体验的人**；能单独给某个账号改（用户定）. *2026-12-11: no trial (item 44)* | 开始时把天数记下来，改默认就不会把别人正在跑的体验缩短 |
| 7 | 怎么认人 | **不在 App 里做登录**：用户在 Sky Studio 建一把 `sk-` key，粘进 SkyCut 设置；**一把 key 同时管授权和积分**。以后做浏览器里点「同意」的一键连接（用户：key 像 fal 那样比较省力）*(one-click Connect done 2026-12-11: item 45)* | SkyCut 为 fal Key 做的那一套（钥匙串、设置里一行、清单按提供方列不列、花钱的闸、进度）几乎照用；登录界面、token 刷新、Google 回调全省了 |
| 8 | 接口放哪 | **放在 Sky Studio 网站那个仓库**（`api/skycut/v1/`：`me`、`models`、`uploads`、`jobs`、取消），复用网站现有的生成、扣积分、失败退款；**不在网关里再接一遍各家模型**。Sky Studio 那边用户另开窗口做，这边只给指令 | 同一家模型两份接入、两份价格、两份退款迟早对不上；网关走另一本账，SkyCut 花的积分不会出现在 Sky Studio 的积分明细里 |
| 9 | 自带 fal Key 那条路 | **不留**：Sky Studio 那边接好之后从 SkyCut 删掉。upscale、克隆声音（Zonos2）在 Sky Studio 加；**upscale 只用两个模型**（用户 10-27 定，先前记的「Seedance pro」就是字节这一档）：Topaz `topaz/upscale/video/generative`（Starlight Precise 2.6、放大 1–4 倍、出 H.264）和字节 `fal-ai/bytedance-upscaler/upscale/video`（pro 档、aigc 预设、high 保真度、帧率和原片一样），就是 SkyCut 现在模型表里的 `topaz-generative`、`bytedance-pro` | 它直接跟自己的积分生意抢客人，又是第二套要维护的代码（`Sources/SrtFlow/Fal/` 18 个文件、模型表、价格、接口定义快照） |
| 10 | Sky Studio 要不要做成 MCP | **以后做**一个网上的 MCP，建在 v1 接口上，给 ChatGPT 聊天窗口、Claude 网页版这类只能连网上 MCP 的；**SkyCut 里剪片照旧走 SkyCut 的 `generate_media`** | 走 SkyCut：成品直接落进工程文件夹、AI 接着 `add_clips`；upscale 和克隆要处理本机素材，网上的 MCP 碰不到；花钱的闸、进度、按工程排队都在 SkyCut；同一个对话里两个都能生成视频的工具会让 AI 犯迷糊 |
| 11 | 水印长什么样 | **Sky Studio 的 logo**（`SKY_STUDIO_LOGO/SVG/SkyStudio_logo_vector_transparent.svg`，白字透明底，加一点阴影），**同一时刻只在一处，在四个角和正中之间随机跳**，四角大、正中小（用户定）；每 4 秒换一次、不连续两次落在同一处，四角宽约画面短边的 25%、正中约 15%，不透明度 70%（我提、用户：可以）。**只加在导出的成片上** | 要显眼、随机跳不好裁掉。黑字那个在暗画面上看不见，黑底那个自带底色 |
| 12 | 先支持哪些 AI 客户端 | **先保证 Claude 和 Codex**；Kimi、GLM、WorkBuddy 以后（用户定） | 这个客户用 Codex；SkyCut 的 MCP 是标准协议，GLM 的 Coding Plan 本来就接进 Claude Code 用，Kimi Code、腾讯 WorkBuddy 也认 MCP，难的是每家读说明的规矩和模型剪得好不好 |
| 13 | 客户的电脑 | Apple 芯片；**要求升到 SkyCut 要求的系统**（转写、按文字剪、生成字幕要 macOS 26）（用户定） | |
| 14 | Apple 开发者账号和公证 | **客户确定买了再办**（99 美元 / 年）（用户定） | 在那之前，客户第一次打开要去「系统设置 → 隐私与安全性 → 仍要打开」。换签名会让已装的人系统授权重给一次，越早换代价越小 |
| 15 | 团队 | **第一版只做个人账号**（用户：目前一个人用） | 团队席位、团队钱包以后再做；Sky Studio 已经有团队和团队积分 |
| 16 | upscale 一次最长多少 | **和 Sky Studio 网页一样：30 秒**（服务器收 30.5 秒以内的），**两头的余料算在里面**：超了先少留余料，选中的那段本身就超过 30 秒，告诉用户一次最多 30 秒、先切开。上限由服务器在 `/models` 里报，SkyCut 不写死（我提、用户 10-27：可以） | 规则只留一份，以后要放宽只改服务器、SkyCut 不用发版。网页定 30 秒，是因为字节 pro 每秒视频要约一分钟（30 秒 4K 近两小时）。现在走 fal 时 Topaz 能送 300 秒、字节不限 |
| 17 | upscale 帧率上限 | **30 fps**（29.97 算在内），60 fps 的源直接说不支持（我提、用户 10-27：可以） | 要 upscale 的多半是 AI 生成的低清片段（24 / 30 fps）；fal 处理 60 fps 要两倍的钱和时间；和 Sky Studio 网页同一条规矩。现在走 fal 时帧率不限 |
| 18 | 先做 B 端还是 C 端 | **先做 B 端**：客户在网站上建 key、粘进 SkyCut，用户在后台手动开通正式版。**C 端先只放「联系开通」**：设置里、导出面板、AI 没开通时的提示（*the AI is never refused since 2026-12-11, item 39*）都写同一个邮箱 support@skystudioai.com（写上账号邮箱），**不开网页**（用户 10-27 先定开网页、当天改成软件里写邮箱）；浏览器里一键连接、网站上付款以后再做（用户 10-27 定；*one-click Connect done 2026-12-11, item 45*）。**2026-11-05 定了网站上自助购买**，见下文「自助购买 Pro」；做好之前照旧写邮箱 | 前几个客户都是单独谈、手动开；付款页要先定 C 端卖什么、多少钱。写邮箱不用等 Sky Studio 做页面、不会 404，AI 没开通时也能把邮箱原样转告用户；以后做付款页再让 `/me` 给网址 |
| 19 | 导出面板的「去除水印」 | 要加水印时导出面板显示一行「导出的视频会带 Sky Studio 水印」和开通写哪个邮箱，**不拦着导出**；付的是开通正式版，不按次去水印（用户提、我补细节，10-27） | 先带水印导出看看效果也行；按次去水印要每次上报（第 2 条） |
| 20 | 体验按什么记 | *2026-12-11: no trial (item 44).* **每台 Mac 一次、每个账号一次**（Sky Studio 那边和用户 10-27 定）：SkyCut 发硬件 UUID 的哈希（`X-SkyCut-Machine`，原始编号不出本机）；这台 Mac 用过了 `/me` 回 `free` + `trial_unavailable: machine_used`，SkyCut 要说清楚；开始了的体验换 Mac 照样有效 | 不然换个账号就能一直体验 |

## 两边怎么分

**Sky Studio（用户另开窗口做，这个仓库不写）**：一把 key 认人；`skycut_settings`（默认体验天数、三种状态的默认开关、最低版本）和
`skycut_entitlements`（每个账号：体验从哪天开始、记下的天数、体验到哪天、付费到哪天、单独设的开关）两张表；后台改这些的页面；`api/skycut/v1/` 的几个接口：

| 接口 | 做什么 |
| --- | --- |
| `GET /me` | 是谁、余额、`plan`（`free` / `trial` / `pro`）、体验从哪天到哪天、没给体验的原因、`features: {mcp, watermark}`、这份回答能用到哪天（`valid_until`）、最低版本、同时最多几个任务、充值地址。账号第一次来（这台 Mac 也没体验过时）就开始体验 |
| `GET /models` | SkyCut 能请求的模型、积分价和上限（`limits`：最长几秒、最高帧率、输出最多多少像素、上传多大；第 16、17 条）。id 用 Sky Studio 自己的名字，不是 fal 的端点号 |
| `POST /quote` | 只报价、不扣钱，**每种都能报**：和 `/jobs` 扣钱用同一个计价函数（upscale 宽于 16:9 按高一档收、4K 像素数封顶、按 0.1 秒计），SkyCut 不另抄一份计价规矩；SkyCut 面板和 AI 确认里显示这个数，提交时当 `max_credits` |
| `POST /uploads` | 给一个上传地址（R2 预签名，复用网站现有的上传凭证） |
| `POST /jobs` | 提交生成，立刻回任务号；按估价先冻结积分、失败只退一次；带 `max_credits`（用户同意过的上限），服务器算出来更贵就拒 |
| `GET /jobs/{id}` | 阶段、排队位置、已用时间、典型时长、结果地址、实际扣了多少；**立刻回、不等**，带 `poll_after_seconds`（照这个间隔再问） |
| `POST /jobs/{id}/cancel` | **只能取消还在排队的**、退款；开始了的回 `not_cancellable`、不退 |

出错一律带 `code`：`invalid_key`、`upgrade_required`（版本太老）、`insufficient_credits`（带余额和充值地址）、`price_changed`、`invalid_request`、`rate_limited`（模型那边限流）、
`not_cancellable`、`too_many_jobs`（同时最多 3 个任务）、`not_found`、`provider_error`。**接口最后以 Sky Studio 仓库里的接口文档为准**，SkyCut 照那份做。
upscale 那一份复用 Sky Studio 网站 10-27 上线的视频 upscale（Sky Studio 仓库的 #223）：规则只有它的 `shared/videoUpscale.ts` 一份，两档叫 `topaz-starlight` /
`bytedance-upscaler-pro`，档位 1080p / 2K / 4K 按输出的短边（和 SkyCut 的 `FalUpscaleTarget` 一个口径）。

**SkyCut（这个仓库）**：

1. **key 和授权**（5a 已做，[Sky Studio 账号](../architecture/sky-studio-account.md)）：key 存钥匙串（身份类的名字照旧用 SrtFlow 前缀，见 [产品名与代码名](../architecture/product-name.md)），
   设置里单独一节「Sky Studio」；启动时、回到 SkyCut 时、每小时看一眼，到时候了才问 `/me`；连不上服务器时照上一次的回答用到 `valid_until`
   （服务器定：现在是 72 小时和体验 / 正式到期取早的，不是原来写的 7 天），过了就当免费版。
2. **`watermark` 开关**（5b 已做，2026-10-28 打开）：每条导出管线最后叠一层水印，只有一处共用的叠加（剪辑导出、AI 的 `export_video` 都经过它）；预览、AI 用 `look` 看时间线、
   生成和 upscale 的成品都不加；导出的结果里告诉 AI 带了水印、为什么。压缩、烧录字幕这两个只处理用户自己文件的工具不加。
3. **`mcp` 开关**（5b 已做，2026-10-28 打开；*removed 2026-12-11, item 39: no AI gate*）：挡在 App 收到工具调用的地方，**不放在 `skycut-mcp` 小程序里**（谁都能自己写一个小程序去连 App）。工具清单照常列出来，调用时回
   「这台 SkyCut 还没开通 AI 剪辑」和下一步怎么做；`get_status` 报现在是免费 / 体验还剩几天 / 正式。
4. **生成改走 Sky Studio**：`generate_media`、`upscale_clip`、配旁白的克隆换成调 `api/skycut/v1`；钱从美元换成积分：**每日上限默认 1,000 积分**
   （Sky Studio 一个积分标价 1 美分，等于现在 fal 那一档默认的 10 美元），超了照旧要确认码；模型和价格从 `/models` 来，不写死。
   本机的分工不变：upscale 先裁片段（前后各多留 1 秒）、去掉声音再上传，拿回成品自己把原片的声音封回去；克隆从素材里截一段人声当样本。
   upscale 的档位、上限同样从 `/models` 来：Sky Studio 只接第 9 条那两档，`FalUpscaleModels` 里另外四档（Topaz precision、FLUX 两档、字节 standard）跟着 fal 那条路删掉；
   上限照第 16、17 条，面板和 `upscale_clip` 在提交之前就说清楚（超长先少留余料、选中的本身超了说先切开、超 30 fps 说不支持）；要扣多少问 `/quote`，提交时把它当 `max_credits`。
   fal 那两处默认值（Topaz 的 `H264_output` 默认出 HEVC、字节的 `target_fps` 默认插帧成 30 fps，`checks/Fal/schemas/` 里查得到）Sky Studio #223 已经在服务器上显式传了，
   字节的帧率取自上传的那个文件。SkyCut 现在等 25 分钟就替 fal 取消（`FalUpscaleTier.maxSeconds`），字节 pro 30 秒 4K 要近两小时：改成按服务器给的典型时长等；
   SkyCut 退出了，任务在服务器上照样做完，重开之后按记下的任务号取回（成品永久在用户的作品库里，见下一节）。
5. **删掉 fal 那条路**。

## Sky Studio 定稿之后（2026-10-27，Sky Studio 仓库 `feat/skycut-api` 的 08bd908a）

写这一节时（2026-10-27）接口还没上线（后端在做），先照文档写；**2026-10-28 接口已上线**（见文档开头的记录：上线后用户给自己开了正式版、
测试版对着真服务器回归过，5b 的开关随后打开）。和这份方案上面写的不一样、SkyCut 要跟着改的（第 6 刀，除了注明 5a 的）：

- 每个请求带 `X-SkyCut-Machine`（硬件 UUID 加 SkyCut 的盐做 SHA-256），`/me` 缺它回 400；`/me` 新字段 `trial_started_at`、`trial_unavailable`、`valid_until`、`max_running_jobs`（5a 已做）。
- 没有长轮询：`GET /jobs/{id}` 立刻回、带 `poll_after_seconds`，照这个间隔再问。
- 只能取消还在排队（queued）的任务；开始了的回 `not_cancellable`、不退款 —— 停止 / `cancel_job` 要照实说「已经开始了，取消不了，积分已经花了，成品照样会进作品库」。
- 成品不再 24 小时过期：upscale、图片、视频、音乐、旁白、音效都**长期存进用户的作品库**（用户自己删），`result.url` 是永久地址、另带 `generation_id`；
  只有克隆声音不进作品库，留 60 天（带 `expires_at`）。作品库里的 upscale 是 SkyCut 上传的那段（无声、两头各多 1 秒）的放大版。SkyCut 照旧下到本机、自己封回原声。
- 每个账号同时最多 3 个任务（queued + running，`/me` 的 `max_running_jobs`），第 4 个回 `too_many_jobs`（带 `limit`、`running`）：SkyCut 在本机排着、一个做完再提交下一个。
  不按每分钟次数限流；`rate_limited` 只表示模型那边限流。
- free 也能花积分生成，plan 只管 MCP 和水印；只扣个人钱包（团队成员也一样）；正式版由后台手动开通，没有付款流程。
- `/quote` 每种都能报价：估价、确认码一律用它，不再用本机的单价表。
- upscale 的 `params.source` 要取自**导出后的那个片段文件**（宽、高、秒数、帧率），不用时间线上的数；服务器重读文件，差太多回 `price_changed`。
- 模型 id 用 Sky Studio 的：`seedream5-flash`、`minimax-h3`（文生视频、图生视频两个 kind 都用它）、`lyria-3-pro`、`topaz-starlight`、`bytedance-upscaler-pro`、
  `eleven-v4`、`sonilo-sfx`、`zonos2`。MiniMax H3 的分辨率只有 `480p` / `768p`（小写，没有 1080p），时长 5–15 秒。
  （这是 10-27 那一版合同；10-30 的多模型合同起 H3 多模态还有 2K / 4K、10-31 起有别的 1080p 视频模型，档位一律以 `/models` 为准，
  [Sky Studio 的任务](../architecture/sky-studio-jobs.md)第四节。）
- 每种用哪些字段见文档的「Per kind」：旁白、克隆、音效的文字都放 `prompt`，克隆的声音样本放 `inputs.reference_audio_url`（走 `/uploads`，不收 data URI）。
- `phase` 只有 `queued` / `processing` / `saving`（下载是 SkyCut 自己的阶段）。
- `/uploads` 的 `purpose`：`video`（mp4 / mov，≤ 200 MB）、`image`（jpeg / png / webp，≤ 30 MB）、`audio`（wav / mp3，≤ 15 MB），60 天后自动删。
- fal 实测账单带来的（所有价格都从 `/models` 和 `/quote` 拿，不写死；定价依据在 Sky Studio 仓库 `docs/credits/skycut-audio-unit-economics-2026-10-27.md`）：
  - **克隆**：fal 每次请求至少按 1 分钟收，所以每次 2.5 积分、不管长短。**不要一句一句送**：一次送多句，不超过各语言的字数上限（Unicode 字符数：英 800、
    西 / 法 / 德 / 意 / 葡 650、日 280、中 220、韩 320），拿回 WAV 在本机按句切开（3 分钟的解说一句一句送约 90 积分，整段送约 12.5）；超了回 `invalid_request`
    （`field: "prompt"`，带 `limit`）。闲置后第一次可能排队 2–4 分钟（冷启动），之后约 20 秒；输出单声道 44.1 kHz 16 位 WAV。
    这改了 SkyCut 现在「一句一句送 fal」的做法：按句切开要知道每句在哪，第 6 刀定怎么切（用 SkyCut 自己的转写和静音检测）。
  - **音效**：0.45 积分 / 秒，每次至少按 3 秒收。
  - **旁白**：每 1000 字符 20 积分，每次至少 1 积分。`words` 是 Eleven 的 timestamps 原样：分块给出 `characters` 和每个字符的开始、结束时间（**字符级，不是词级**），
    要自己拼成词。输出 MP3 44.1 kHz 128 kbps。
- 没变的：`Bearer sk-…` 认证、`X-SkyCut-Version`、错误格式、不需要 CORS、upscale 的上限（30.5 秒、30 fps、4K 像素、200 MB）。
- 「联系开通」那一页和 `/me` 的 `upgrade_url`：**不要了**（第 18 条，用户 10-27 改成软件里写邮箱 support@skystudioai.com）。

## 分刀（每刀一个 PR）

1. 这份方案 + 真 Codex 的冒烟报告。
2. 修：工具会悄悄丢掉不认识的参数（冒烟里 Codex 给 `set_text` 传了 `end`，被忽略了）。
3. 修：「连接」AI 客户端时留的配置备份，权限比原文件宽。
4. **水印**：做出来、接进所有导出入口，**开关先默认关**（授权接上之前什么导出都不加），留一个只给测试用的打开办法；先渲一张样片给用户看，再定数字。
5. key + `/me` + 两个开关接上，拆成两步：**5a** Sky Studio 账号（key、`/me`、此刻的授权、设置里一节，只读不拦，照定稿的文档做、本机假服务器测）；
   **5b** 照两个开关拦（MCP 的门、导出水印、导出面板写开通的邮箱、结果里告诉 AI）。本来打算挂着等接口上线再合；2026-10-28 用户定绿了的 PR 直接合，
   所以 5b 合进去时先关着（`SkyCutGates.enforcedByDefault = false`，测试开关 `skystudio.testGates` 只能打开）：开早了之后打的包里谁都问不到授权，
   用户自己的 AI 剪辑也被挡住。**2026-10-28 Sky Studio 的接口上线、用户给自己开了正式版、测试版 0.18.49 对着真服务器走完回归，单独一个 PR 打开。**
6. 生成、upscale、克隆改走 Sky Studio（2026-10-28 接口上线、合同冻结在 Sky Studio main 5c8d6a0d）。拆四个 PR：**6a-1** 任务的接口（`/models`、`/quote`、`/uploads`、`/jobs`、轮询、取消、下载，`SkyStudioJobRun`；假服务器测，见 [Sky Studio 的任务](../architecture/sky-studio-jobs.md)；#267 已合）、**6a-2** upscale 换过去（加积分的每日上限、清单按 Sky Studio 的 Key 列；#268 已合，2026-10-28 真积分测过）、**6b** `generate_media`（图、视频、音乐、音效走 Sky Studio，`model` / `options` 两个参数删掉，fal 的生成那一套删掉、只留配旁白用的）、**6c** 配旁白和克隆。
   2026-10-29：6b 五类真实生成、6c 旁白 / 合批克隆 / queued 退款均完成；检查与账见 [验收报告](../reports/2026-10-29-sky-studio-generation-and-voice.md)。累计 gross353.5 / 上限500，退款另列2.5，保守剩146.5。
7. 删掉 fal 那条路（第 6 刀上线之后）：已实施删除 Key / 设置 / 客户端 / 模型 / 接口快照与刷新工具，共用传输 / 阶段 / 按天账改为 CloudMedia，保留工程历史美元字段；本地验证和最终 CI 结论见验收报告。

## 自助购买 Pro（2026-11-05 拍的板）

> 2026-11-05 用户拿一份讨论稿来问（只有一个 Pro、月付 / 年付、软件费和积分分开、付款放在 Sky Studio、用现有的 Dodo 账号），讨论后拍了下面几条。
> **2026-11-06 已上线**：Sky Studio PR #238 已合并并正式发布，SkyCut 官网 PR #325 的价格与购买入口已合并发布。SkyCut 客户端 #319、#321、#322、#323 已合进 main（授权刷新、读新字段和购买链接、第 3 台 Mac 的提示、快到期和宽限提醒），并随 0.18.59 于 2026-11-06 发布；本机 App 已于同日更新到 0.18.61。两边代码由 Codex 写、Claude 调度和验收（用户 11-05 定）；SkyCut 这边一条一个小 PR。
> 本节共第 21–38 条：退款、一次性的一年给谁、体验送多少积分，11-05 当天定了（第 28、21、23 条）；11-06 补了税、宽限、提醒、官网入口、结账语言和地址、老用户与拒付、商务客户（第 29–36 条），另补购买页按语言显示价格与切换未付结账（第 37、38 条）。
> **第 34 条的积分包调整与第 37、38 条已于 2026-11-06 随 Sky Studio PR #239 上线**（见文首）；上面那段 PR #238 的上线记录不包含这些调整（11-06 上午记这一句时，它们还在另一个 PR 里改）。
> Dodo 后台的设置用户在测试和正式两个模式都点好了，见「Dodo 能做什么」里的「后台的设置」。
> 第 18 条「C 端先只写邮箱」和下面「我定的细节」里原来的「一把 key 算一个席位」现由这一节取代；客户端购买链接改动已合并，App 发版状态以上文为准。

上线与验收记录（Claude 于 2026-11-06 提供）：

- **Sky Studio 发布**：PR #238 已合并，main 为 `42c39f34`，部署 `dpl_6XCmGtENoGHW2n4RyG1aLLZBAJbX` 按 Sky Studio 仓库的受控发布流程提升至 6 个正式域名。
  顺序为合并 → 待发布部署 READY → 逐个核对 6 个域名仍指向旧部署 → 临时打开 `ENABLE_CONTROLLED_PRODUCTION_RELEASE`、重跑该次 main 的 Playwright → 发布 workflow 提升、上线后冒烟通过 → 开关关回 `false`。
- **正式库与产品**：6 份迁移已套用，迁移前后授权数据校验值不变。Dodo 正式产品为月付 `pdt_0NrJuEpCy79ptZcST7VGI`、年付 `pdt_0NrJuFdqhMTJXj4ifSOR0`、微信一年 `pdt_0NrJuGMpuYmECz48Y6Z3z`；微信一年在 CN 结账总额 ¥999、税 0，照旧不含税。
- **只读核对**：使用正式回调密钥签名的无害探针请求 `skystudios.app/api/dodoWebhook`，正确签名回 200、错误签名回 401；合并前对旧代码、提升前对待发布部署、提升后对正式域名各验一次。
  购买页 `https://skystudioai.com/app/skycut/pro` 和 Mac 管理页均回 200，未登录的接口均回 401；本机复用服务器检查逻辑，只读核对 Dodo 三个产品，`readiness` 为 `true`。
- **SkyCut 官网**：PR #325 合并后，按[官网实际发布链路](../architecture/skycut-website.md#运行与部署)调用 `POST /v13/deployments`，使用 `gitSource`、`ref=main`、`sha=81b6ca887c00663f7e7d9de5dfb4f4b1a76e2a37` 发布，部署 `dpl_7MMY3iAmnbHuizVyfoewBFLt6S67` 为 READY。四语言首页均已有价格区、购买外链和 JSON-LD `offers`。
- **继续观察，不阻塞上线**：测试环境有一个欠费订阅，`2026-11-12T22:31:48Z` 宽限到期后 Dodo 应自动取消，可用 Sky Studio 仓库的 `scripts/observe-skycut-dodo-test.mjs` 只读观察；普通结账页满 24 小时后的终态仍待真实数据。
- **SkyCut App 发布**：用户已拍板，0.18.59 已于 2026-11-06 从 main `81b6ca8` 打包发布，包含 #319、#321–#323；公开下载入口已切换并完整回读核对。本机 `/Applications/SkyCut.app` 当时正在运行而未替换，同日之后已更新到 0.18.61（0.18.60、0.18.61 的发版记录同在下面链接的一节）。产物、固定证书验签与下载证据见[构建与打包「公开下载发布」](../build/build-and-packaging.md#公开下载发布)。

### 拍的板

| # | 问题 | 定了什么 | 为什么 |
| --- | --- | --- | --- |
| 21 | 卖几种 | **只有一个 Pro**，功能都一样：1 人使用、AI / MCP 剪辑、导出不带水印、常规答疑；Claude / Codex 这些 AI 客户端用户自备。**银行卡走订阅**：月付 $19 / ¥129、年付 $149 / ¥999。**微信支付只有「Pro 一年」一次性** ¥999、到期手动续，**微信不做月付**；**一次性的一年也只给微信**，银行卡只走订阅（用户定） | 要简单。Dodo 的微信支付只能一次性付款、不能自动续费，每个月手动付一次太麻烦，所以微信只卖一年。年付折合约 6.5 折 |
| 22 | 软件费和积分 | **分开**：软件费直接收钱，不从积分钱包扣；积分照 Sky Studio 的规矩长期有效，Pro 到期不清空；$20 = 2,200 积分的充值包照旧，只加积分、不延长 Pro（讨论稿原样） | AI 剪辑在本机跑、不花服务器的钱，只能靠软件费收；生成花的是真钱，按积分收。别家多把积分捆在月费里、月底清零（Runway、Descript、OpusClip），分开反而好讲 |
| 23 | 送不送积分 | **月付不送；年付每付一年送 1,000**（订阅每扣一次年费、一次性每买一年）；体验期不另送，沿用 Sky Studio 新账号送的积分（我提，用户：按你说的简化） | 讨论稿里「月付首次送 200」只值约 1.8 美元，拉不动多少人开通，还要定「退订再订算不算首次」「换账号算不算」、退款时怎么扣回。规矩越少越不出错 |
| 24 | Pro 记在哪 | **记在 Sky Studio 账号上**（`skycut_entitlements.paid_until`，和现在后台手动开通是同一个字段），**Key 只用来认出是哪个账号**：先买还是先建 Key、建几把、删了重建，查出来都是 Pro。购买要先登录 Sky Studio，按登录的账号 id 认（Sky Studio 现有的 `createCheckout` 已经把登录用户写进 `metadata.user_id`），**不按邮箱认** | SkyCut 认人的办法不用改；付款页上填的邮箱可能和账号的不一样，按邮箱会对不上 |
| 25 | 「1 人使用」怎么拦 | **一个 Pro 账号同时最多 2 台 Mac**：服务器按 `X-SkyCut-Machine` 数这个账号用过的电脑，**和 Key 无关**（一把 Key 装两台 = 2 台；两把 Key 各装一台 = 2 台；同一台换 Key、重装系统还是 1 台）。30 天没来查过授权的那台不再算；Sky Studio 网站上列出用过的 Mac 和最后使用时间、能自己移除；第 3 台来查时回免费版并说明原因，已经在用的两台不受影响。**写进购买条款，上线第一天就执行**（我提，用户：按你说的做） | 防一份 Pro 给十个人用（「拼车」、卖共享 Key）。积分在同一个账号上，共享 Key 等于让别人花你的积分，挡得住散户、挡不住工作室老板给员工用。2 台是照顾一个人有台式机加笔记本。仓库公开，改代码的人挡不住，这条挡的是最常见的随手共享。先不限、以后再加，就成了对老用户改规则 |
| 26 | 取消和到期 | 取消自动续费后**用到已付的那天**。到期**回免费版**：导出带水印、AI 剪辑关掉（*2026-12-11: AI editing stays on, item 39*），工程照常打开、照常手动剪，积分照常用。宣传里不写「授权期内更新」（我提，用户没反对） | 更新本来谁都能下，收费的是功能；写「授权期内更新」会让人以为不续费能停在旧版本上接着用 Pro |
| 27 | 手动开通的 B 端 | **保留**：后台照旧手动设 `paid_until`，多人的客户在后台单独给账号改台数。国内企业要增值税发票、对公转账，只能走这条 | Dodo 是海外的代收方（Merchant of Record），开不了国内发票 |
| 28 | 退不退款 | **都不退**：月付、年付、一次性的一年都不退，只能取消自动续费、用到已付的那天。条款写「已付的费用不退，法律另有规定的除外」（用户定） | 和 Claude、ChatGPT 的订阅一样，也省掉了「退款时扣回赠分」这条规矩。Dodo 仍可能因为纠纷或拒付把钱退回去，首版只记账和人工复核、不自动收回 Pro 和赠分，见第 35 条 |
| 29 | 含不含税 | **不含税**，和现有的 7 个积分包一样（Dodo 里 `tax_inclusive: false`）：标价 $19 / ¥129，欧盟等地结账时按所在地另加税；购买页写明「价格不含税」。微信那款（一次性的一年，¥999）如果加税后超过微信 **¥1,000 上限，只有这一款改成含税、总额正好 ¥999**；测试环境实测中国大陆税为 0，所以目前照旧不含税（用户 11-06 定） | 到手的钱不随买家所在地变；和现有产品一个口径。微信只有这一款需要保住 ¥1,000 内的可支付总额，不能因此把订阅或积分包也改成含税 |
| 30 | 宽限期怎么算 | **只有自动续费扣款失败才有 7 天宽限**：期间照常是 Pro，Dodo 自动重试扣款、提醒用户更新付款方式。**补交成功后，Dodo 从补交那一刻重新起算一个周期**：11 月 1 日续费失败、11 月 5 日补交 → 下次扣款 12 月 5 日；Pro 的到期日照 Dodo 的下次扣款日，不会断档，宽限的那几天（最多 7 天）不收费。11-06 测试环境实测：失败那期的下次扣款为 12/05 21:34，补交后变为 12/05 21:43；原先按惯例猜的「仍从 11 月 1 日算、12 月 1 日扣款」作废。7 天后还没付上，Dodo 取消订阅、Pro 结束，之后再买是新订阅、从买的那天算。**用户自己取消的用到已付那天、没有宽限；微信一次性的一年到期那天结束、没有宽限**（**11-06 实测更正，Claude 定**） | 我们的到期日必须和 Dodo 下次扣款同一天，不然用户付了钱、12/1 到 12/5 之间反而掉回免费版；补交后再去改 Dodo 的扣款日又绕又容易出错，所以照 Dodo |
| 31 | 快到期提醒 | 不会自动续费的 Pro（微信一次性的一年、已经点了取消续费的订阅）**到期前 7 天在 SkyCut 里提示**还剩几天、不会自动续费，附购买地址；商务手动开通按第 36 条联系客服续约。`/me` 告诉 SkyCut 会不会自动续费（用户：微信的可以有这个提示） | 微信不能自动续费，到期直接回免费版，不提醒容易断掉 |
| 32 | 官网放不放价格 | **购买页上线之后，再在 SkyCut 官网放价格和购买按钮**（用户 11-06 定） | 先有能买的地方，再引人去买 |
| 33 | 结账页语言 | **所有购买的 Dodo 结账页语言都跟 Sky Studio 网站当前界面语言走**：积分包、订阅、一次性都一样；中文用简体中文（用户 11-06 定） | 用户在网站选的语言应当延续到付款，不能到了结账页又换成别的语言 |
| 34 | 填不填地址 | **按付款方式分两个按钮：「微信支付」和「银行卡等其他方式」**。微信那条只开微信，只要国家和可选邮编（minimal address），预填中国 / 人民币；其他方式那条不含微信，照旧完整地址。**订阅只有银行卡；一次性的一年只有微信**（用户 11-06 定，取代当天更早的「所有结账都不要地址」）。**积分包恢复拆按钮以前的样子，每个档位一个按钮**：有存卡就是一键付款，否则打开 Dodo 结账页，由用户在 Dodo 页面上自己选付款方式，地址照旧；只保留「结账页语言跟网站语言」（用户 11-06 改定，取代积分包按付款方式拆按钮的决定）。**积分包调整已于 2026-11-06 随 Sky Studio PR #239 上线**（原先写的「正在另一个 PR 里改，还没上线」是 11-06 上午的状态） | 微信不需要填完整地址，银行卡等其他方式仍要保留所在地和税费所需的信息；Pro 的付款方式与地址规则不变，积分包恢复每档一个入口并保留结账页语言跟网站语言 |
| 35 | 老用户与拒付 | **SkyCut 目前没有外部用户**（11-06 只有用户自己在用），不做旧 B 端保护、不回填。Dodo 发生拒付 / 强制退款时，**首版只记账 + 人工复核，不自动收回 Pro 和赠分**（用户 11-06 同意） | 没有旧用户就不用制造旧席位保护或历史回填；拒付和强制退款的原因需要人工确认，首版不让钱的状态直接误删软件授权和积分 |
| 36 | 商务客户 | **以后仍有商务客户直接找用户买**，每个账号允许几台 Mac 在后台能手动调，默认 2 台。`/me` 带 `pro_source`（`subscription` / `one_time` / `manual`）；商务（`manual`）开通的快到期提醒**不给购买链接，改写客服邮箱 support@skystudioai.com 续约**（用户 11-06 定） | 商务客户的台数和续约单独谈，不能被默认两台卡住，也不能把后台手动开通的客户引去自助重复购买 |
| 37 | 购买页价格按语言 | **Sky Studio 购买页在简体中文下只显示人民币，并显示微信一次性一年；其他语言只显示美元，只有月付和年付两个方案**（用户 11-06 定）。**状态：2026-11-06 随 Sky Studio PR #239 上线**（原先写的「正在另一个 PR 里改，还没上线」是 11-06 上午的状态） | 用户 11-06 在正式环境的英文页面上提出，与 SkyCut 官网价格的做法一致 |
| 38 | 换方案不卡人 | **只有一个没付完的结账不挡用户**：点别的方案时，服务器自动关掉旧结账再建新的；**只有旧结账已有付款在处理中或已成功时才等确认**。已经关掉的旧结账，迟到的付款照样入账，Dodo 后台的「不允许多个订阅」兜底（用户 11-06 提出，Claude 同意）。**状态：2026-11-06 随 Sky Studio PR #239 上线**（原先写的「正在另一个 PR 里改，还没上线」是 11-06 上午的状态） | 未付款的旧结账不应挡住换方案；处理中或已成功的付款等确认，迟到付款仍须入账 |

同类软件的价（2026-11-05 查的第三方整理，各家来源有出入，只看量级；年付折合每月 / 月付）：Descript Creator $24 / $35、Hobbyist $16 / $24，Submagic Starter $12 / $19，
OpusClip Pro 约 $14.5 / $29，Runway Standard $12 / $15，Screen Studio $9 / $29；剪映 SVIP 连续包年 ¥599、单月 ¥79。海外的价在中间；人民币比剪映贵不少，
但用户本来就是自己付 Claude / Codex 的人。用户实际每月花的是 SkyCut 加上 AI 客户端（约 $20），合计四十美元左右。

### Dodo 能做什么（2026-11-05 查的官方文档）

- **订阅**：取消分成两个开关「Allow Cancellation at Next Billing Date」「Allow Immediate Cancellation」（changelog v1.113.28），用户在 Dodo 的客户门户里自己点；
  扣款失败有宽限期（1–30 天，期间状态 `past_due`）。回调有 `subscription.active` / `renewed` / `plan_changed` / `on_hold` / `cancelled` / `expired` 和 `payment.succeeded`。
  11-05 调研时，Sky Studio 的回调（`api/dodoWebhook.ts`）只处理充值包的一次性付款；订阅事件接入已随 Sky Studio PR #238 于 11-06 正式上线。
- **固定人民币价**：Localized Pricing 能按币种设固定价，订阅也适用、续费保持这个价，按账单国家定币种；按固定价收时换汇费（2–4%）由我们出。
  文档示例只有 INR / EUR；**11-06 正式环境的微信一年产品在 CN 结账总额 ¥999、税 0，仍不含税**（第 29 条）。
- **微信支付**：币种 USD / CNY，**只能一次性付款**，不能自动续费（changelog v1.94.0：「Not supported (one-time payments only)」）。
- **支付宝**：只有**支付宝香港**（AlipayHK），只给账单地址在香港、用港币付的人，同样**只能一次性**、不出现在订阅的结账页（changelog v1.118.3）。
  大陆支付宝文档里没有。所以人民币的自动续费实际只能用 Visa / Master 双币卡。
- **手续费**：Sky Studio 的实际账单是每笔 4% + 0.40 美元、每次提现 5 美元、每笔退款 1 美元（退款时手续费不退；Sky Studio 仓库 `docs/credits/dodo-payments-fees-2026-09-11.md`）。
  Dodo 价格页另写订阅加 0.5%、美国以外的卡加 1.5%，那份账单里还没有订阅，等第一笔订阅账单核对。照价格页算，$19 月付约 7–8%，$149 年付约 5–6%。
- **后台的设置**（用户 11-05 / 06 在测试和正式两个模式都点好了，截图核过；Dodo 的接口改不了这些，只能在后台点）：
  Subscriptions Settings 里 Allow Multiple Subscriptions 关；宽限期开、7 天、到期选 Cancel Subscription；客户门户里不能自己换套餐（Allow Subscription Updates 关：
  开着的话年付能在门户里降回月付、按比例退钱，绕过「不退款」）、不能立即取消、能到下次扣款日取消、取消时不打折、不能暂停；Collect Plan Change Payments by Payment Link 关
  （换套餐直接扣已存的卡）。Payment Methods 里微信支付开着；Settings → Pricing 的 Adaptive Currency 一直开着（现有积分包就在用，不改）。
- **密钥和接口**：网站在用的 `DODO_PAYMENTS_API_KEY`（Sky Studio 仓库本机的 `.env.local` 里也有）是正式环境的；11-05 用户另放了测试环境的 `DODO_TEST_API_KEY`。
  建产品、设人民币固定价、管回调、开客户门户都有接口，交给 Codex 写成能重复跑的脚本：先在测试环境建好、把整套购买流程跑通，审过再在正式环境照做。
  11-05 查过正式环境：0 个订阅，7 个产品都是一次性的积分包，所以改订阅相关的全局设置不影响现有生意。

### 两边怎么分（自助购买）

**Sky Studio（Codex 在 Sky Studio 仓库里做。那边跑 CI 要花钱，整件事只开一个 PR、分几个提交，用户 11-05 定）**：

1. 三个产品：Pro 月付订阅、Pro 年付订阅（这两个只给银行卡，设美元价和人民币固定价）、Pro 一年一次性（只给微信支付、只有人民币 ¥999）；默认不含税，微信一次性款的条件例外按第 29 条。
2. 登录后的购买页，结账时带账号 id；客户门户只开「到下次扣款日取消」。
3. **付款和宽限分开记**：扣款成功时把 `paid_until` 往后延（订阅：延到 Dodo 给的下次扣款日，补交后的新周期照第 30 条；一次性：从「现在」和原来的 `paid_until` 里较晚的那天往后加一年），送积分按付款编号去重。
   自动续费失败、核实进入 `past_due` 时，宽限**单独记为 `grace_until`（Dodo 的 `past_due_ends_at`），不写进 `paid_until`**；`paid_until` 仍只表示已支付 / 手动授予的到期时刻，宽限中可以已经过去。`/me` 按有效的付费和宽限共同决定 `plan` / `features` / `valid_until`，客户端不另造宽限。
   补扣成功清除相应宽限；取消、过期、扣款失败需要同步状态和宽限，状态本身不增加付费天数；各来源仍取有效的较晚期限，不误伤手动开通。
4. 台数：按账号数最近 30 天来查过授权的 Mac。现有的 `skycut_machines` 一台电脑只记最后是哪个账号用的（`last_user_id`），可能要改成按「账号 + 电脑」记；
   `/me` 多一种回免费版的原因（台数满了）；网站上列出这个账号的 Mac、能移除。
5. `/me` 给购买地址（第 18 条当时删掉的 `upgrade_url` 加回来），并告诉 SkyCut 这个 Pro 会不会自动续费（第 31 条）；购买条款写上「1 人使用、最多 2 台 Mac」和「已付的费用不退，法律另有规定的除外」。

**SkyCut（这个仓库，一条一个小 PR）**：

1. **#321 已合**：可选读取 `/me` 的新字段；没开通时，设置、导出面板、AI 被挡时的那句话，用服务器给的购买地址，没给地址时照旧写邮箱。
2. 没开通时一回到 SkyCut 就马上问一次 `/me`：原来要距上次超过 30 分钟才问（`SkyStudioRefresh`），用户在浏览器付完钱切回来会还显示免费版。**#319 已合**：不是正式版时回到 SkyCut 距上次超过 1 分钟就问。
3. **#322 已合**：第 3 台 Mac 照服务器原因说清楚账号已经用满后台给的台数、这台免费，并给管理 Mac 的地址；没有管理地址就给客服邮箱，不诱导重新购买。
4. **#323 已合**：不会自动续费的 Pro 到期前 7 天，在设置和导出面板提示还剩几天、不会自动续费，普通来源附购买地址、商务来源写邮箱续约；宽限期提示扣款失败、Pro 保留日期和更新付款方式。台数满了优先显示台数提示；功能仍只听 `plan` / `features` / `valid_until`（第 30、31、36 条）。

### 这一节里我定的细节（要改再改）

- 宽限期里的账号，购买页只给「更新付款方式」，不能另买一个新订阅（第 30 条；Dodo 那边也关了同时多个订阅，服务器再挡一道）。
- 体验期里买 Pro 立刻生效，没用完的体验天数不另加。
- 月付转年付走 Dodo 的换套餐、按比例补差价，转过去时同样送 1,000。
- 有自动续费在跑时不让再买一次性的一年（不然两边都扣钱）；一次性的一年从原来的到期日往后接着加。
- 体验期同样最多 2 台 Mac；后台能给单个账号改台数（B 端多席位）。

## AI editing for everyone, no trial (2026-12-11)

> Discussed with the user on 2026-12-10 / 11 over several rounds (quotes verbatim). A friend downloaded SkyCut, tried AI editing and
> found nearly every tool refused until a Sky Studio key started the 7-day trial. The user: 「我觉得应该下载了，就能使用 … 我希望用户体验好了，
> 他们自然会去购买。」「体验结束后 AI 照样能用，只是导出一直带水印，靠水印促成购买。」 Offered (A) no trial at all or (B) a 7-day
> watermark-free trial: 「1: 甲」, no trial. Items 39–45 are all in force; they supersede the rules marked above.

| # | Question | Decided | Why |
| --- | --- | --- | --- |
| 39 | Who may use AI editing | **Everyone, on every plan, with or without a Sky Studio key, forever.** No plan, missing key, unanswered or expired licence check, offline Mac or Mac limit ever refuses an AI (MCP) tool: SkyCut has no AI gate and no longer reads the server's `features.mcp`. Supersedes item 4's "MCP is the paid core", item 5's `mcp` switch, item 18's sentence for a refused AI and item 26's "AI editing turns off" | An account must never get less AI with a key than without one; the user wants people to try it at once and buy because it is good |
| 40 | Free and Pro | **Free = AI editing + exports with the watermark.** SkyCut Pro (prices unchanged, items 21–23) = exports without the watermark + Sky Studio's editing styles and craft cards (`features.recipes`, unchanged) + 2 Macs per account (item 25) + the yearly plan's credits (item 23) | The watermark is what leads to buying (「靠水印促成购买」) |
| 41 | The AI's own review exports | `export_video preset=quick_review` keeps the watermark too | Its resolution can be raised: a review export without the watermark would be a way around Pro |
| 42 | Anonymous use | SkyCut without a key **never contacts the server about the plan**: no anonymous switch, nothing new is sent anywhere | No account needed means no account asked for, not even behind the user's back |
| 43 | Sky Studio-only work | generate_media, upscales, cloned voices / the voice library / change_voice, Sky Studio's voices, editing styles and craft cards ask for the account only when used, with their existing "no key" answers, worded for these rules | They spend credits or read Sky Studio's content: the account is theirs, not the editor's |
| 44 | The trial | **No SkyCut trial.** Supersedes items 6 and 20. Sky Studio's default trial length goes to 0 only after the SkyCut release that makes AI free; Settings still shows a trial an account holds (granted by hand in Sky Studio's admin console); the "this Mac already had a SkyCut trial" line is gone | A trial only gated AI editing, which is now free |
| 45 | Connecting | ~~One-click "Connect Sky Studio" is step 2, a later task~~ **Superseded 2026-12-11 (user): one-click Connect ships with this release.** Settings → Sky Studio → Connect Sky Studio… opens the browser; the user signs in, types the 6-digit code SkyCut shows and clicks Allow; the key comes back to SkyCut by itself, never shows in the browser, and replaces the old one only once Sky Studio confirmed it. Pasting a key stays, behind "Paste a key instead". Disconnect revokes a key Connect made; a pasted key is only removed from this Mac ([account](../architecture/sky-studio-account.md) "Connect") | One click instead of making and pasting a key (the user, 12-10/11) |

What SkyCut does (2026-12-11, one PR; the rules in [Sky Studio account](../architecture/sky-studio-account.md) "AI editing on every plan"):

- The router asks nothing about the plan (`SkyStudioAccount.aiRefusal`, `SkyCutGates.aiAllows` and the licence's `mcp` flag are gone;
  the stored answer still keeps `features.mcp` for older builds). The calls that read the licence, the key or `/me` have it prepared
  where the router used to wait, before their line, Stop check, round or window (the account step, `AIAccountStep`, after review
  round 1 of PR #603): get_status, get_settings / set_settings, recipes, save_recipe, craft_cards, export_video (the first export after
  launch or after buying Pro must not carry the watermark only because `/me` had not answered), generate_media, upscale_clip,
  change_voice, the voice library and characters, add_voiceover with a Sky Studio voice; a paid tool without a key answers its own
  missing-key error there; nothing else waits for the keychain or `/me` (skycut_guide above all).
- Words: Settings' Sky Studio section, the Pro lines in Settings and the export panel (the no-key case: Pro starts with connecting a
  Sky Studio account), the styles' tooltip, every AI-facing sentence (get_status' `skycut_plan` without `ai_tools`; how to get Pro
  there only for when the user asks, never a `next_step` on a plain free plan; the guide's plan paragraph; styles and craft cards
  need SkyCut Pro, never "a trial").

Rollout:

1. This SkyCut PR, released as a new SkyCut version.
2. Ops turns on `features.mcp` for the free plan in Sky Studio's production settings now, so older SkyCut builds with a key already
   get AI editing.
3. Sky Studio's default trial days go to 0 only after the new SkyCut is released.
4. Later, another task: Sky Studio's code defaults, the purchase page's copy, the trial when its default is 0.
5. The website copy (FREEWEB1) goes live together with the SkyCut release that makes AI free.
6. One-click connect (item 45) ships with the same SkyCut release, after the Sky Studio side is live (an older Sky Studio answers
   Connect with 401 / 404 and SkyCut offers paste).

## 我定的细节（用户没反对；要改再改）

- 席位按账号用的 Mac 台数算（第 25 条，2026-11-05 取代原来的「一把 key 算一个席位」）；建 key 时起个名字（比如「剪辑部 1 号机」），SkyCut 不上报电脑名（电脑名里常带人的真名）。*One exception since 2026-12-11 (item 45): Connect, which only the user starts, sends the computer name so Sky Studio names the key after this Mac; it is shown only to the account that allowed it.*
- 服务器能告诉老版本 SkyCut「请更新」（`upgrade_required`），以后改接口不怕老版本突然坏掉。
- 水印的位置序列每次导出按一个种子定：同一次导出里能复现，不同的导出不一样。
- 没开通 MCP 时工具清单照常列（AI 知道有这些工具，才能告诉用户去开通）。*Moot since 2026-12-11: every plan runs every tool (item 39).*

## 还没定、以后再说

- Sky Studio 的网上 MCP（第 10 条）；团队席位、团队钱包；~~浏览器里一键连接~~ (item 45, 2026-12-11)；Apple 公证；Kimi / GLM / WorkBuddy。
- Claude 桌面版的「连接」还没在真机上跑过（它开着时要重启才认新配置），之后补。
- Codex 每次工具调用要带整份工具清单（约 2.7 万输入 token，见冒烟报告），免费版撑不完一次完整剪辑；以后可以给 Codex 精简清单（它的配置能只开一部分工具）。
