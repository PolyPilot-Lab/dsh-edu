# DSH-EDU 品牌与视觉素材说明

DSH-EDU 衍生自 [ccch1mneyyy/dsh-go](https://github.com/ccch1mneyyy/dsh-go)（主体代码沿用 [AGPL-3.0](LICENSE)）。

## 已移除的上游非开源素材

上游 `dsh-go` 中不在 AGPL-3.0 授权范围内的品牌与吉祥物素材已全部剔除或替换：

- 原 `DSH Go` 名称、鱼尾与气泡图形（`app/assets/brand/`、`brand_glyph.g.dart`、Android/iOS/macOS/Windows/OHOS 启动与状态栏图标含 `app/windows/runner/resources/app_icon.ico`、`app/assets/agents/dsh.png`）
- 原桌宠、桌面组件与吉祥物包（`deepy-whale`、`whale-girl`、`pink-fish`、`tooling/companion/whale-girl.character.json`、`app/tool/pet_src/`、Android/OHOS `companion_widget_*.png`）
- 原鲸屿场景图与求 Star 贴纸（`app/assets/whale_island/covers/`、`app/assets/whale_island/cutouts/`、`app/assets/star/`）
- 原鲸尾动画精灵图与测试金图（`app/assets/whale/`、`app/tool/whale_src/`，以及 `app/test/{pets,star,whale_island,launch,drawer}/goldens/` 与 `app/test/{settings,shell,chat,onboarding,update,usage,wallpaper,share,workspace,landscape}/goldens/` 中含上游吉祥物、鲸尾或品牌标识的截图金图）
- 原官网与仓库展示图（`site/`、`docs/assets/` 原图）

## DSH-EDU 原创替换素材（AGPL-3.0 开源许可）

以下由 DSH-EDU 原创制作的图形、图标与代码均与本仓库主体代码一致，采用 **[AGPL-3.0](LICENSE)** 开源发布，便于下游完整合规再分发：

| 素材 | 位置 | 说明 |
| --- | --- | --- |
| DSH-EDU 翻开书本与微光图标 | `app/assets/brand/emblem.svg`、`app/assets/brand/dsh-edu-icon-1024.png`、`app/assets/brand/mac_tray.png`、`app/assets/agents/dsh.png`、`app/lib/ui/shell/brand_glyph.g.dart`、`app/windows/runner/resources/app_icon.ico`、Android/iOS/macOS/OHOS 启动与通知/组件图标 | DSH-EDU 原创极简几何标识与 AI 辅助生成的原创图标（含 Windows 多尺寸 ICO 16–256px），不含任何鲸鱼或上游吉祥物元素（AGPL-3.0） |
| README 展示头图 | `docs/assets/hero-dsh-edu.jpg` | DSH-EDU 原创开源宣传头图（AGPL-3.0） |
| README 互动白板预览图（浅 / 深） | `docs/assets/edu-board-showcase-light.png`、`docs/assets/edu-board-showcase-dark.png` | 基于内置微积分示例通过 Flutter 白板组件离屏渲染生成的 2x 原创展示图（暖白板 / 黑板双主题，无真实学生数据，AGPL-3.0） |
| README 原页对照与遮答案预览图（浅 / 深） | `docs/assets/edu-source-reveal-light.png`、`docs/assets/edu-source-reveal-dark.png` | 基于合成高等数学定积分示例通过 Flutter 原页查看组件渲染生成的 2x 原创展示图（浅 / 深双主题，无真实学生数据，AGPL-3.0） |
| 纯矢量活动指示器 | `app/lib/ui/chat/widgets/whale_tail.dart` | 以 Canvas 三段极简脉动条替代原鲸尾位图精灵（AGPL-3.0） |

## 教学白板打包开源手写字体（SIL OFL 1.1）

DSH-EDU 在教学白板书写表面随包分发以下 SIL Open Font License 1.1 开源手写字体（均与 AGPL-3.0 兼容，由 `app/tool/sync_pp_hand_fonts.py` 转换为 Flutter 跨平台静态 TrueType 资产，并登记于 `app/lib/ui/settings/font_licenses.dart`）：

| 字体与 Flutter 族名 | 仓库位置 | 许可与说明 |
| --- | --- | --- |
| Edu Hand CN Medium（`EduHandCn`） | `app/assets/fonts/LxgwWenKai-Medium-Subset.ttf` | SIL OFL 1.1（Copyright 2021-2026 LXGW; Copyright 2020 The Klee Project Authors）；白板中文与数学手写子集（w500，8,877 字形 / 8,806 码位，3,845,616 B） |
| Caveat Medium / Bold（`EduHandLatin`） | `app/assets/fonts/Caveat-Medium.ttf`、`app/assets/fonts/Caveat-Bold.ttf` | SIL OFL 1.1（Copyright 2014 The Caveat Project Authors）；白板拉丁手写静态字重实例（w500 / w700，350 字形 / 203 码位） |

第三方开源字体、语音模型与运行时组件的许可信息仍完整保留于 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

## 社区交流素材

- `docs/assets/edu-qq-group-qr.png`：README 中的 QQ 体验群二维码卡片，由 QQ 客户端导出并裁剪圆角；卡片内含 DSH-EDU 图标，中央 QQ 企鹅标识归属腾讯，仅用于引导扫码加入体验群，不属于 AGPL-3.0 原创软件素材。
