# 在 DSH Web 实测 OpenDesign 的 DeepSeek

在已安装 DSH Web 0.3.0-rc.3、Chrome、Node 24 和 pnpm 11 的 Mac 上，从本仓库根目录准备插件。

```sh
pnpm install --frozen-lockfile --ignore-scripts
pnpm build
pnpm pack --pack-destination dist
node scripts/opendesign.mjs --preflight
```

预检会启动隔离的 DSH 和无头浏览器，通过课堂按钮发送开课指令，核对工具定义后在本机结束。预检不调用模型。日常的 `pnpm check` 也不包含付费测试。

准备好 OpenDesign Router 的 AMR API Key 后，在终端执行 `./scripts/OpenDesign.command`。隐藏提示出现后输入密钥。直接按回车可退出。不要传命令行密钥或写入配置文件。

线上模式先向 `https://amr-link.open-design.ai/v1/models` 核实 `deepseek-v4.1-flash` 是否可用。随后最多发出 5 次推理请求，会消耗 OpenDesign 额度。临时转发器只发送课堂指令、相关历史、课堂工具定义和回执。它替换宿主的工作区系统提示，去掉无关工具，并跳过后台自动命名请求。该流程检查受限工具环境里的真实模型调用。没有预填正确答案或模型回复。

完成或中途出错时，查看本次输出目录 `artifacts/opendesign-*/` 下的 `result.json`。每次运行使用独立目录。以 `success` 和已完成检查为准。成功时还应有课件和五张截图，分别记录开课、课堂、错题、复测和追问。打开课件手工复核讲解质量，再检查追问是否说明交换位置不会改变黑点数量。截图与记录仅保留在本机。
