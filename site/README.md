# dsh-edu.com 官网

Astro 纯静态站点。首屏是一块可以直接拖动的活体白板，下面按「追问 → 声画同步 → 教学守护 → 可动实验 → 原页溯源 → 错因首诊 → 下载」的顺序滚动叙事。

```bash
cd site
npm ci
npm run dev      # http://localhost:4321
npm run build    # 输出 dist/，可直接部署到任意静态托管
```

## 约定

- **零境外依赖**：脚本、字体、图片全部同域自托管，不引用 Google Fonts 或公共 CDN（大陆访问会挂起）。`site.yml` 在 CI 里检查构建产物中的外部 URL。
- **首帧即完成图**：服务端直接渲染完整白板（`src/lib/curve.ts` 前后端共用一份坐标），动效只在其上叠加笔迹，脚本加载失败也能看到完整内容。
- **动效分档**：`src/layouts/Base.astro` 在首帧前按 `prefers-reduced-motion`、省流量、低内存/低核数和触屏判定 `data-motion-tier`（0 静态 · 1 轻量 · 2 移动端 · 3 桌面满血）。减少动画时交互照常可用。
- **字体**：霞鹜文楷、Caveat、JetBrains Mono（均为 SIL OFL 1.1）按页面实际用字子集化。改了手写区域（`hand-zh` 元素或 `<!-- hand -->` 区块）的文案后，重新运行 `tools/subset-fonts.py`（用法见脚本头注释）。
- **GSAP**：通过 npm 依赖引入，使用 GSAP 标准免费许可（非 AGPL），未复制其源码进仓库。

## 部署

`dist/` 是纯静态目录，`public/_headers` 为 Cloudflare Pages 的缓存头配置。也可以用 nginx 直接托管 `dist/`。
