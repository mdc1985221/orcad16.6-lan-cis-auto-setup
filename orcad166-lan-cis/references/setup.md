# 自动配置说明

## 前提

目标电脑已安装可正常启动的OrCAD Capture CIS 16.6、可用许可和32位Access ODBC驱动；共享库管理员提供现有DBC/MDB及目录结构。缺少安装/驱动时由维护者先处理，脚本不会重建数据库或自动下载软件。

## 站点配置

分发包根目录的site.example.json仅含虚构示例。维护者复制为site.local.json，填写：

| 配置项 | 含义 |
|---|---|
| SharedRoot | `\\服务器\共享名`，实际可访问的UNC共享根 |
| Dsn | 现有DBC的DSNName，必须一致；脚本目前支持英文字母、数字、下划线、连字符 |
| DbcRelativePath | 正式DBC相对共享根的位置 |
| DatabaseRelativePath | MDB相对共享根的位置 |
| SchematicRelativePath | OLB目录相对共享根的位置 |
| FootprintRelativePaths | PCB封装/焊盘目录的相对路径数组，均应实际存在 |
| DatasheetRelativePath | 规格书目录相对共享根的位置 |
| DriveLetter | 可选映射盘符，默认G；已占用则保留原盘，配置使用UNC |
| NoMapDrive | true时不创建映射盘，直接使用UNC |
| IniPath、CaptureExe | 可选；自动识别不唯一时由AI查明后填入 |
| NoCredentialPrompt | 可选；已有认证的无人值守流程可设true，认证失败就停止 |
| OutputDirectory | 可选报告目录；不填时在桌面生成CIS-Setup-Reports |

路径以实际站点为准。JSON中的反斜杠需双写，可让AI生成。账号密码不放JSON。已有共享认证不再询问，否则Apply时调用Get-Credential；本地命令执行权限、企业策略仍需遵守。

## 运行

小白：完整解压、保存并关闭Capture、双击根目录一键配置CIS.cmd，必要时输入账号密码。首次各公司站点的信息由维护者填好一次，分发给内部同事时携带site.local.json；向公共Git发布时绝不能带上它。

AI或维护者：

```powershell
# 在包的根目录运行；预演只写本地报告，不改ODBC、INI或映射。
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\orcad166-lan-cis\scripts\Start-CISSetup.ps1 -Preview
# 计划正确后执行，自动备份、配置、回读和连接检查。
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\orcad166-lan-cis\scripts\Start-CISSetup.ps1
```

ExecutionPolicy Bypass只影响这次进程，不改变系统策略。注册表使用CurrentUser/Registry32；不会改System DSN，但同名User DSN优先级需要注意。失败会尝试恢复本次INI和用户DSN，备份在报告目录；断电或进程被强制终止不保证自动回退。

## 自动发现限制

Capture从运行进程、CDSROOT、App Paths和常见安装目录发现。产品版本依据ProductVersion而不是可能只有补丁名的FileVersion。INI从HOME\cdssetup\OrCAD_Capture下唯一16.6候选发现；这不是有效INI的最终证明。Capture中 `Window → Session Log` 的 `INI File Location` 是核对依据。修改前Capture必须退出，脚本不会强杀。

保留原INI编码及其他库，追加空闲Dir序号。正式DBC与本机自带Demo分别指向自己的文件。不要将Demo相关历史猜测作为所有版本的产品规则。

## 检查和排障

桌面报告含setup.log、plan.json、INI/用户DSN备份和verification.txt。SUCCESS表示本机设置与静态连接检查通过，仍需实际放置和文档打开验收。STOPPED或FAIL时让AI读报告继续定位。日志、备份、数据库均不上传公共仓库。

| 症状 | 核对 |
|---|---|
| 无法访问共享 | 公司网络、凭据、共享及NTFS权限；同服务器错误1219时不要自动清空所有连接 |
| 找不到驱动/连接失败 | 必须32位Access驱动与32位实际连接；不要直接复制其他电脑驱动DLL |
| 普通料号/封装/类别被当文件打开 | 维护者检查对应Browse标志，不用Ignore破坏属性传递 |
| ORCIS-6129 | 查具体触发文件路径，错误码本身不能区分网络/路径/字段错误 |
| 单个Datasheet打不开 | 先确认文件存在，再看本机PDF/XLS/DOC/图片默认程序；缺失文档不等于客户端全坏 |
| 改配置无效果 | 是否改错INI、Capture未退出覆盖了修改、不同用户会话看到不同映射 |

共享MDB多用户锁权限按实际使用方式交管理员配置，不能随意删除活跃LDB文件。Browse策略只报告不自动改动。公开版不附带共享库维护/批量修改脚本。
