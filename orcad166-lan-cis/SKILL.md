---
name: orcad166-lan-cis
description: 自动配置和排查Windows上的OrCAD Capture CIS 16.6局域网共享Access元件库，包括共享访问、32位ODBC、本机INI、符号封装目录及连接验收；使用用户自己的站点配置，不包含公司库数据。
---

# ORCAD16.6 局域网CIS库一键配置

尽量由AI完成客户端配置，只有共享凭据由用户直接在系统窗口输入。先读 [自动配置说明](references/setup.md)。本技能不预设公司服务器、DSN、目录结构或料号；使用用户提供的 `site.local.json`。未知站点信息先从用户已有本机配置/管理员交接资料发现，不能猜测网络地址或数据库名。

## 执行

1. 找到分发包根目录的site.local.json；没有则从site.example.json创建本地副本，填真实共享根、DBC/MDB相对路径、DSN、符号/封装/规格书目录。不要提交本地副本，不保存密码。单独安装技能时，查找用户指定的配置文件，并用Start脚本的 `-ConfigPath` 指定。
2. 先调用 `scripts/Start-CISSetup.ps1 -ConfigPath '<配置文件>' -Preview` 预演。它自动发现安装与HOME下唯一16.6 INI。INI候选仅是推断，有Session Log时核对 `INI File Location`；多候选由AI继续查日志并在本地配置中填IniPath/CaptureExe。
3. 用户已授权本机配置，计划正确且Capture正常退出后，去掉Preview执行。脚本备份并配置当前用户32位ODBC和本机INI，使用UNC路径保留已有库，不改共享DBC/MDB。必要的命令审批按环境要求执行。
4. 查看桌面CIS-Setup-Reports报告。失败时不声称完成，检查备份/回退记录；不强杀未保存工程、不盲装驱动、不删除全部网络连接。
5. 启动Capture，核对有效INI，实际放置器件、预览封装、打开一个已确认存在的文档。静态检查通过不能替代GUI验收；无UI能力时明确待验收项。

## 判断边界

- 自动写入仅针对已验证的Capture 16.6 +32位Access ODBC。其他版本先核对再适配。
- 当前用户DSN避免管理员权限；整机所有用户需要各用户运行或管理员系统DSN部署。共享认证可能需用户输入；密码不传聊天或拼到命令行。
- 只有普通字段错误勾选Browsable时，字段值才可能作为文档打开。Browse、Ignore和FieldName含义不同，不自动修改共享字段策略；其他站点可能有多个合法文档字段。
- 找不到文档、文档为空、网络认证失败和文件关联缺失分别处理，不用近似型号替代缺失规格书。
- Capture封装预览不代表PCB Editor的psmpath/padpath已配置。
- 不包含公司历史审计、库文件或账号信息；运行生成的日志与备份也只留本地。

当前附带脚本有语法和INI保留性测试来源，公开参数化版本需在使用者环境预演并现场验收；不能声称已在所有全新客户端实测。
