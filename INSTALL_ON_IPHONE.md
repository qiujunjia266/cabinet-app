# 把「个人内阁」装到你的 iPhone（Windows 零基础图文步骤）

这份手册写给**从来没有用过 Xcode、命令行或 GitHub 的人**。全程只需要你的 Windows 电脑、一根数据线、免费 Apple ID 和免费 GitHub 账号，一分钱也不用花。

---

## 一句话原理

Windows 不能编译 iPhone App，所以我们用 **GitHub 免费提供的云端 Mac** 把代码编译成一个安装包（IPA），再用 **Sideloadly** 用**你自己的免费 Apple ID** 给它签名，装进你的 iPhone；**你的大模型 API Key 只存在手机本机，不会上传到 GitHub，也不会发给任何人**。

> 因为用的是免费 Apple ID，签名有效期是 **7 天**，到期后照着第 7 步重新签一次即可，App 和里面的聊天记录都会保留。

---

## 需要你本人提供或确认的信息

| # | 信息 | 谁提供 | 用途 | 注意事项 |
|---|------|--------|------|----------|
| 1 | 应用名称（默认「个人内阁」） | 你确认 / 可改 | 显示在 iPhone 主屏幕图标下面 | 默认已设好；想改名就改 `D:\liaotian\CabinetApp\Resources\Info.plist` 里 `CFBundleDisplayName` 对应的 `<string>个人内阁</string>`，保存后重新跑一次云端编译。见第 2 步 |
| 2 | GitHub 账号（免费注册） | 你本人注册 | 存放代码、触发云端 Mac 编译 | **新建仓库时必须选 Public（公开）**：免费账号每月有 2000 分钟免费额度，但 macOS 云端编译按 10 倍计费；私有仓库会快速耗尽免费额度，超额后需付费，所以选 Public 最省事。公开仓库里只有源代码，**没有任何密钥、Apple ID 或 API Key**，安全 |
| 3 | Apple ID（邮箱） | 你本人 | Sideloadly 签名用，证明「这个 App 是我自己装的」 | 建议专门注册一个**备用免费 Apple ID 只用于侧载**，不要拿日常主账号（含面容 ID、支付、iCloud 的主账号）来签；**不要把密码发给我或写进项目** |
| 4 | Apple ID 密码 + 双重认证 | 你本人填写 | 填进 Sideloadly 的密码框，用于给你自己的 App 签名 | 免费 Apple ID 请填 **Apple ID 主密码**，再按提示输入发到 iPhone 的 6 位验证码；**强烈建议专门注册一个备用免费 Apple ID 只用于侧载，不要使用主账号**。App 专用密码仅适用于付费 Apple Developer 账号，免费账号不要填 |
| 5 | iPhone 开发者模式 + 证书信任 | 你本人在手机上点「打开 / 信任」 | 允许系统运行自签名 App | 手机会要求输入锁屏密码并重启，属于正常现象，见第 5 步 |
| 6 | 至少一家大模型服务的 API Key | 你本人注册并充值 | 让 App 里的内阁成员真的能回答问题 | 推荐 DeepSeek（便宜，注册送额度）；Key 在 **App 内部填写**，绝不写进 GitHub 项目或发给我，见第 6 步 |
| 7 | 每 7 天手动续签 | 你本人确认并操作 | 免费 Apple ID 的签名 7 天过期 | 建议手机日历设一个「第 6 天续签」提醒；操作只要 1 分钟，见第 7 步 |
| 8 | iPhone 系统版本 ≥ iOS 17 | 已确认满足 | App 最低运行要求 | 设置 → 通用 → 关于本机 → iOS 版本可自行核对 |

---

## 完整安装步骤

### 第 1 步：把项目上传到 GitHub（Windows 上操作）

1. 打开浏览器访问 `desktop.github.com`，下载并安装 **GitHub Desktop**（免费，一路点下一步即可）。
2. 打开 GitHub Desktop，点右上角 **「File」→「Add local repository」**（添加本地仓库）。
3. 「Local path」里选择或粘贴：`D:\liaotian`，点 **「Add repository」**。
   - 如果提示「这不是一个 Git 仓库 / Create a repository here」，点 **「create a repository」** 继续。
4. 在下方 **「Create a Repository」** 窗口里：
   - `Name` 填：`cabinet-app`（或任意英文名字）
   - **Visibility 一定选 `Public（公开）`**（公开仓库才能免费用 macOS 云端编译；私有仓库会按 10 倍消耗每月 2000 分钟免费额度，超额需付费）
   - 不要勾选 "Add a README file" 也无所谓，勾了也不影响
   - 点 **「Create Repository」**。
5. 回到主界面，左侧「Files（文件）」列表会列出要上传的文件：
   - **不要上传 `.workbuddy` 文件夹**（里面是 AI 的工作记录，与 App 无关）。我已经在项目里放好了 `.gitignore`，正常情况下它会自动被忽略；如果你在列表里还是看到 `.workbuddy`，**把它的勾选取消掉**。
   - 确认列表里能看到 `CabinetApp` 文件夹、`CabinetApp.xcodeproj` 文件夹、`.github` 文件夹（里面是云端编译脚本）和 `.gitignore`。
   - 在左下角「Summary」里随便写一句，例如 `initial`，点 **「Commit to main」**。
6. 点上方蓝色大按钮 **「Publish repository」**：
   - 勾选 **「Keep this code private」不要勾**（保持公开）
   - 点 **「Publish Repository」**。
7. 上传完成会显示「View on GitHub」之类的按钮；点它打开网页，或者浏览器访问 `github.com/你的用户名/cabinet-app`，确认能看到 `CabinetApp.xcodeproj` 和 `.github` 两个文件夹。

> 想改主屏幕应用名称的话，现在就可以用记事本打开 `D:\liaotian\CabinetApp\Resources\Info.plist`，把 `<string>个人内阁</string>` 改成你喜欢的名字并保存，然后回到 GitHub Desktop 点「Commit to main」→「Push origin」即可。不改就跳过。

---

### 第 2 步：让 GitHub 云端 Mac 编译出安装包

1. 在浏览器打开你的仓库页面 `github.com/你的用户名/cabinet-app`。
2. 点页面上方标签栏的 **「Actions」**。
   - 第一次进来会显示一个灰色页面，点 **「I understand my workflows, go ahead and enable them」**（我了解，启用工作流）。
3. 左侧列表点 **「Build iOS Unsigned IPA」**；右侧点 **「Run workflow」** 按钮。
4. 弹出的小窗口里：
   - `Branch` 选 `main`
   - `configuration` 保持默认 `Release`
   - 再点绿色的 **「Run workflow」**。
5. 页面会出现一条正在转圈的任务，点进去看实时日志。**等大约 5–15 分钟**，直到出现绿色对勾 ✅（变成红色 ❌ 就是编译失败，把报错截图发给我）。
6. 成功之后拉到页面最下方 **「Artifacts（产物）」** 区域：
   - 点 **「CabinetApp-unsigned-ipa」** 下载（会下载一个 zip 文件，需要登录 GitHub 才能下载）。
7. 在 Windows 里右键这个 zip → **「全部解压缩」**，得到 **`CabinetApp-unsigned.ipa`**。记住它存放的位置（比如桌面）。
   - 这就是「未签名的安装包」。Windows 打不开它很正常，下一步交给 Sideloadly。

---

### 第 3 步：安装 Sideloadly 并连接 iPhone

1. 浏览器打开官网 `sideloadly.io`，点 **「Download」** 下载 Windows 版（选 `Windows` 那个，免费）。
2. 双击安装，一路点下一步；首次打开 Sideloadly 时，如果提示安装 **Apple 驱动 / iTunes 组件 / Bonjour**，点 **「是 / Install」** 让它装完（不装可能认不到手机）。
3. 用数据线把 iPhone 连到 Windows 电脑。
4. iPhone 屏幕上会弹出 **「要信任此电脑吗？」** → 点 **「信任」**，并输入手机锁屏密码。
   - 如果没有弹窗：拔掉数据线重插，或换一根能传数据的原装/认证线（有些线只能充电不能传数据）。

---

### 第 4 步：用你的 Apple ID 签名并安装

1. 打开 Sideloadly，界面上方有几个输入框：
   - 把刚才解压出的 **`CabinetApp-unsigned.ipa`** 直接**拖进** Sideloadly 的 IPA 拖放区域（或点旁边的文件夹图标选择它）。
   - **Apple ID**：填你自己的 Apple ID 邮箱（例如 `xxx@icloud.com`）。
   - **Password / 密码**：填你自己的 Apple ID 密码（免费 Apple ID 填主密码，随后按提示输入双重认证 6 位验证码；不要把密码发给我或写进项目）。
2. **一定不要勾选「Change Bundle ID」**（改了以后每 7 天续签会被当成新 App，聊天记录会丢）。其他选项保持默认即可。
3. 点 **「Start」** 按钮。
4. 可能弹出 Apple 双重认证（2FA）：输入发到你 iPhone 上的 6 位验证码，点确定。
5. 等 1–3 分钟，底部状态栏出现 **`Done` / `App installed successfully`** 就装好了。
   - 如果提示 `ERROR` 并把错误文字贴给我，我帮你判断；常见原因是密码错误、双重认证超时、或网络连不上 Apple 服务器；短时间内不要反复重试，以免 Apple 临时锁定账号。
6. 此时 iPhone 主屏幕上图标可能是**半透明/白图标**（还没信任证书），先别急，做第 5 步；若信任证书后仍显示系统默认空白图标，说明图标未补齐，不影响使用。

---

### 第 5 步：在 iPhone 上打开开发者模式并信任证书

这两步**必须你本人在手机上点**，我无法代劳：

1. 打开 **「设置」→「隐私与安全性」→「开发者模式」**。
2. 把 **「开发者模式」开关打开**，按提示点 **「打开」**，手机会**自动重启**（正常，别慌）。
3. 重启后打开 **「设置」→「通用」→「VPN 与设备管理」**（老版本 iOS 叫「描述文件与设备管理」）。
4. 在里面点 **你用来签名的 Apple ID 邮箱**（也可能显示为 `Apple Development: 你的名字 (XXXXXXXXXX)` 之类的开发者描述文件）。
5. 点 **「信任」**，再弹窗点 **「信任」**，输入锁屏密码。
6. 回到主屏幕，图标应该变清晰并显示蓝色「个人内阁」图标；若仍是系统默认空白图标，说明图标未补齐，不影响使用。点开「个人内阁」能正常进入即成功。

---

### 第 6 步：填入你自己的 API Key，开始提问

1. 打开 App，点底部标签 **「设置」→「服务提供方（5 家预设可编辑）」**。
2. 点 **「DeepSeek」**（或其它你注册过的服务；预设里已有 DeepSeek 等 5 家，也可以新建自己的）。
3. 在 **「API Key（仅存本机钥匙串）」** 一栏粘贴你自己在 DeepSeek 官网注册并充值后生成的 Key（`sk-` 开头）。
   - 会要求 Face ID / 指纹 / 锁屏密码验证，验证通过后才允许保存——这是保护你的密钥。
   - Base URL 必须是 `https://` 开头，App 不允许明文 `http` 传输密钥。
4. 点 **「保存」**。
5. 回到底部标签 **「发起讨论」**，输入你想讨论的问题，选好内阁成员，开始讨论即可。
   - 如果讨论页顶部黄色提示「部分服务尚未配置 API Key：DeepSeek」，回到第 6 步确认已保存；缺失 Key 的成员会记为失败发言，不会中断全场讨论。
   - **Key 只存在你这台 iPhone 的钥匙串里，不进 iCloud 备份、不上传到 GitHub。**

---

### 第 7 步：每 7 天续签一次（1 分钟搞定）

免费 Apple ID 签的 App **7 天后过期**，到期再打开会闪退或提示无法打开。续签方法：

1. 手机继续用数据线连着电脑、Sideloadly 保持已安装。
2. 把**同一个** `CabinetApp-unsigned.ipa` 再拖进 Sideloadly，**不要勾「Change Bundle ID」**，Apple ID 密码照旧填好并完成双重认证，点 **「Start」**。
3. 看到 `Done` 就续好了，**App 和所有讨论记录、成员设置、API Key 全部保留**。
4. 建议现在就在手机日历里加一个重复提醒：「每 6 天给个人内阁续签」。
5. Sideloadly 自带自动刷新守护进程（auto-refresh daemon），可在 Sideloadly 设置里开启以自动续签；仍建议保留日历提醒兜底。

---

## 常见问题排查

| 现象 | 原因 | 怎么解决 |
|------|------|----------|
| 主屏幕是**白图标 / 半透明图标**，点开提示「未受信任的企业级开发者」或闪退 | 还没开开发者模式，或没信任证书 | 严格做第 5 步：设置 → 隐私与安全性 → 开发者模式（打开并重启）→ 设置 → 通用 → VPN 与设备管理 → 点自己的名字 → 信任；若信任后仍是系统默认空白图标，说明图标未补齐，不影响使用，正常打开即可 |
| 用了 7 天后**突然打不开 / 闪退** | 免费 Apple ID 签名过期 | 做第 7 步续签，数据不会丢 |
| GitHub **Actions 变红 ❌** | 代码编译报错或工作流配置问题 | 点进红色任务，拉到底部看红色报错行，**把报错截图发给我**，我负责改代码和脚本 |
| GitHub Actions 页面找不到下载文件 | 任务还没跑完，或者没登录 GitHub | 等绿色对勾出现；下载 Artifact 需要先登录 GitHub 账号 |
| Sideloadly **连不上手机 / 一直转圈** | 缺驱动、数据线只能充电、或手机没点信任 | 首次运行按提示装 Apple 驱动和 iTunes 组件；换一根能传数据的线；拔插后在手机上点「信任此电脑」并输锁屏密码；电脑重启再试 |
| Sideloadly 提示密码错误 / -22406 / Guru Meditation | 密码填错（免费 Apple ID 误填 App 专用密码）、双重认证超时、或 Sideloadly 版本过旧 | 免费账号改填 Apple ID 主密码 + 6 位验证码；到 sideloadly.io 升级到最新版；短时间内避免连续重试，若提示账号被锁到 appleid.apple.com 解锁 |
| 提示「无法安装 / 应用 ID 冲突」 | 勾选了「Change Bundle ID」，或同名 App 已装过 | 取消勾选「Change Bundle ID」；若之前装过改过 ID 的残余，先在 iPhone 上长按删除旧图标再装 |
| 打开 App 提问没反应、报鉴权失败 | 没填 API Key、Key 填错或余额不足 | 设置 → 服务提供方 → 重新解锁并保存正确 Key，确认 DeepSeek 账户有余额 |
| **为什么 App Store 搜不到？** | 这是你自己签名的个人 App，没有上架、也没经过苹果审核 | 正常现象，自签名 App 只能通过 Sideloadly / Xcode 安装，不会出现在 App Store |

### 免费 Apple ID 的限制说明

- 签名 **7 天有效**，需要每周手动续签一次（第 7 步）。
- 每台 iPhone 上**同时最多安装 3 个**用免费描述文件签名的 App（含本 App）；再装第 4 个会提示 `Maximum number of installed apps using a free developer profile`，需先删掉一个。
- 每 **7 天最多创建 10 个 App ID**（每签名一个全新的 Bundle ID 会占用一个）；不要勾选「Change Bundle ID」，否则会快速耗尽配额并提示 `Your maximum App ID limit has been reached`。
- 不包含 TestFlight 和推送通知能力（本 App 不需要这些）。
- 这些限制是苹果官方规则，与 App 本身无关，任何免费方案都一样。

---

## 备选路径

1. **借一台 Mac 用 Xcode 直接装（最简单，同样免费）**
   把 `D:\liaotian` 拷到 Mac 上，双击 `CabinetApp.xcodeproj` 用 Xcode 打开，数据线连 iPhone，选顶部设备为自己的手机，点运行 ▶；Xcode 会提示用你的免费 Apple ID 签名（同样 7 天有效）。不需要 GitHub、不需要 Sideloadly。
2. **开通付费 Apple Developer（$99/年）用 TestFlight**
   有付费账号后可用 TestFlight 分发，签名 **1 年有效**，不用每周续签，体验最接近正式上架 App。适合想长期稳定使用、不想每周点一次续签的人。

---

## 我能帮什么、不能代劳什么

**我能做的：**
- 修改和补全代码、工程配置、Info.plist、云端编译脚本（已全部配好）；
- 根据你的报错截图/日志定位问题并修好代码或工作流，重新给你可用的安装包；
- 一步一步告诉你每个界面点哪里、填什么。

**我不能替你做的（涉及你的个人账号和设备，必须你本人操作）：**
- 注册 GitHub 账号、注册大模型账号、注册/登录你的 Apple ID；
- 输入你的 Apple ID 主密码、输入 iPhone 双重认证验证码；
- 在 iPhone 上点「信任此电脑」「打开开发者模式」「信任证书」、按 Face ID；
- 填写、保存或查看你自己的大模型 API Key（我不会索取，也建议不要发给任何人）。

> 遇到任何一步卡住，直接把**那一步的界面截图或报错文字**发给我，我继续帮你排。
