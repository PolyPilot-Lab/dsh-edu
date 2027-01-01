# dsh-edu.com 官网

Astro 纯静态站点。首页以「待独立过」为主线。访客用三道预设的选择题体验换题复测，首次无提示答对时，原题和下方的示例记录一起更新。看过提示或选错后答对仍记为受助。网页不接入模型，不保存作答，也不写入客户端账本。

`/tools/` 收纳白板、字幕、互动实验、原页和草稿示例。讲解和图表用于辅助做题，页面不自动播放声音。

```bash
cd site
npm ci
npm test         # Node 22.24，验证选择题规则和图形对应的积分值
npm run dev      # http://localhost:4321
npm run build    # 输出 dist/，可直接部署到任意静态托管
```

## 约定

- **零境外依赖**：脚本、字体、图片全部同域自托管，不引用 Google Fonts 或公共 CDN（大陆访问会挂起）。`site.yml` 在 CI 里检查构建产物中的外部 URL。
- **首帧即完成图**：首页题目和配图、工具页白板在构建时生成。首页不加载工具页的 GSAP 与 Lenis。脚本不可用时，可直接阅读题目和下载客户端。
- **动效分档**：`src/layouts/Base.astro` 在首帧前按 `prefers-reduced-motion`、省流量、低内存/低核数和触屏判定 `data-motion-tier`（0 静态 · 1 轻量 · 2 移动端 · 3 桌面满血）。减少动画时交互照常可用。
- **字体**：霞鹜文楷、Caveat、JetBrains Mono（均为 SIL OFL 1.1）按页面实际用字子集化。改了手写区域（`hand-zh` 元素或 `<!-- hand -->` 区块）的文案后，重新运行 `tools/subset-fonts.py`（用法见脚本头注释）。
- **GSAP**：通过 npm 依赖引入，使用 GSAP 标准免费许可（非 AGPL），未复制其源码进仓库。

## 部署

`dist/` 是纯静态目录，`public/_headers` 为 Cloudflare Pages 的缓存头配置。也可以用 nginx 直接托管 `dist/`。
