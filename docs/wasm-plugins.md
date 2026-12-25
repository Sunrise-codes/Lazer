# Wasm 插件：从导入到第一次搜索

[下载 Wasm Pocket Catalog 示例 ZIP](../examples/wasm/example.wasm.catalog-1.0.0.zip)。在带有 Wasm 插件运行时的 Lazer 中直接导入这个包即可；无需解压、编译、登录或安装开发工具。

1. 打开 **设置 → 插件管理**，点右上角的上传图标 **导入 ZIP**，选择下载的包。确认 **Wasm Pocket Catalog** 已启用。
2. 在账号与平台的音源选择器中选择 **Wasm Pocket Catalog**，返回搜索页。
3. 搜索 `harbor` 应只出现 **Harbor Lights**；搜索 `orbit` 应只出现 **Quiet Orbit**；搜索 `不存在` 应没有结果。也可以搜索 `港湾` 或 `轨道`。数据来自模块内的两首曲目，与设备曲库、网络和账号无关。

示例的 `stream` 操作还会返回一个内嵌原始 WAV 的 `data:` URI。验证脚本会解码并检查两首不同的 1 秒音频。**有效的音频字节不等于所有播放器都支持这个 URI**：Lazer 原生 HiFi 路径将非 HTTP(S) 地址交给本地文件路径处理。验证插件导入时请以搜索为准，不以设备能否发声为准。

## 正在播放页右上角的插件入口

在 `describe` 返回的 `pages` 数组里注册页面，或使用已有的 `host.add_page`。页面设置 `nowPlaying: true` 即可使用播放器右上角入口，图标取自页面的 `icon`，提示文字取自 `title`。只有一个可用页面时点图标直接打开，有多个时由菜单选择。桌面和移动端共用此规则，停用插件会移除它的入口。普通表单页可直接使用。

同一 Wasm 插件可注册最多 16 个页面。每页都可用 `fullPage: true` 和 `body` 布局树自定义 Flutter 界面，并在「插件管理 → 启动页面」中设为首页。页面声明与 Lua 共用同一格式，`page_event` 同时给出页面 ID 和控件 ID。布局示例见[多页面前端与启动首页](lua-plugins.md#多页面前端与启动首页)。

```json
{"providers":[],"pages":[{"id":"notes","title":"歌曲笔记","icon":"lyrics","nowPlaying":true,"elements":[{"type":"text","text":"我的笔记"}]}]}
```

### 实时画布

需要连续绘图和输入的 Wasm 插件可在清单的 `capabilities` 中声明 `page_canvas_v1`，把第二个标准 Wasm ABI 模块命名为 `view.wasm` 并放在 ZIP 根目录。对应的页面增加 `"surface":"canvas"`，可选 `"orientation":"landscape"`。打开页面时创建独立实例，离开页面或禁用插件时释放。多个页面可共享同一模块，通过请求中的 `page` 区分。模块大小、内存和消息上限与主模块相同。

视图模块处理 `page_event`，返回包含 `view` 和可选 `request` 的对象。

```json
{"view":{"size":[640,360],"background":4279244064,"polygons":[[4286688448,10,10,80,10,45,55]],"heading":"预览","text":"点按钮开始","actions":[{"id":"begin","label":"开始"}]}}
```

- `event` 可以是 `open`、`track`、`action`、`frame`、`background` 或 `reply`。首次打开或换歌时提供 `track`，包含标题、艺人、时长和封面种子。无当前歌曲时为 `null`。每次事件提供播放位置 `position`、单调时钟 `time`（均为毫秒）以及 `playing`、`buffering`。需要将动画对齐到拍点的页面可读取同次采样的微秒值 `positionUs`、`timeUs`。
- 页面完成布局后，事件还会提供 `rasterScale`，表示每个画布单位对应的物理像素数。窗口尺寸、系统缩放或设备方向改变时此值会更新。生成文字蒙版的插件可用它决定栅格尺寸，并在下次收到不同的比例时重绘。
- `view` 是完整视图。多边形格式为 `[ARGB,x1,y1,x2,y2,x3,y3,...]`，坐标以 `size` 为基准。最多 4096 个多边形，每个最多 32 个顶点。普通布局显示文字面板，`overlay:"hud"` 可将操作放在画布上方。`actions` 最多显示 24 项，支持 `enabled:false`。
- `animate:true` 订阅帧，前一帧处理完才发送下一帧。`inputs` 包含触控或鼠标事件 `["down"|"move"|"up"|"cancel",pointer,x,y,position]` 以及在 `view.keys` 中订阅的键盘事件 `["keydown"|"keyup",key,position]`。点击页面按钮时，`action` 是插件声明的按钮 ID。
- `request` 每次可请求一个宿主操作，结果作为 `reply` 事件返回，携带原始 `tag` 和 `value` 或 `error`。单次事件链最多 24 步。长文本和歌词先经 `page_chunk` 分批送入模块，其参数为 `{page,kind,data}`。

| `request.op` | 参数及结果 |
| --- | --- |
| `webview_open` | 当前画布可发送 `{"op":"webview_open","url":"https://music.example.com/player"}`。其余参数和权限与主模块相同。 |
| `page_push` / `page_pop` | 当前画布可发送 `{"op":"page_push","id":"detail"}` 或 `{"op":"page_pop"}`。需要 `permissions.navigation`，`reply.value` 为是否受理。 |
| `playback` | 可选 `playing` 和毫秒位置 `seek`，用于暂停、跳转或继续。 |
| `lyrics` | 以 `kind:"lyrics"` 返回多批行数据。每行含 `text,time,words`，逐字时间为 `[开始毫秒,时长毫秒,文字]`。 |
| `audioLevels` | `duration` 为 100 至 10000 毫秒，返回 `[播放位置,低频均方根,平均相邻采样差]` 数组。 |
| `pickText` | 由按钮发起。用 `extension` 指定一个扩展名，或用 `extensions` 指定一组扩展名，如 `["sus","json"]`。选中的 UTF-8 文件以 `kind:"text"` 分块传回，取消返回 `false`。文件上限为 512 KiB。 |
| `read / write / remove` | 需要 `permissions.storage:true`。传入 `namespace`（可省略）和 `key`，或 `perTrack:true` 使用当前歌曲的键。存储按插件 ID 隔离。`write` 接受短字符串或字符串列表，也可用 `pickedText:true` 保存本页最近选中的文件内容。`read` 支持 `streamText:true` 分块读取文本。 |

#### 插件自定义字体

启用 `page_canvas_v1` 的插件可以随 ZIP 携带 TTF 或 OTF。在 `manifest.json` 的 `fonts` 对象中声明别名和相对于 ZIP 根目录的路径。

```json
{"fonts":{"display":"fonts/display.otf","body":"fonts/body.ttf","cjk":"fonts/cjk.ttf"}}
```

每个插件最多声明 16 个别名。别名区分大小写，以英文字母开头，可包含字母、数字、点、下划线和短横线，最长 64 个字符。字体文件不受通用插件包大小额度限制，导入时宿主检查声明、字体文件及其表目录。页面首次打开时加载字体，更新包内字体后再次打开页面即可使用新字形。

在 `view.layers` 的 `text` 和 `button` 数组中，下标 `13` 接受一个别名或按优先级排列的别名数组。文本字重在下标 `8`，按钮可在下标 `14` 指定字重，范围均为 `100` 至 `900`。下面的标签使用 `display`，按钮使用 `body`。两者缺字时都优先尝试 `cjk`。

```json
{"view":{"size":[640,360],"layers":[
  ["text",20,20,240,48,"SCORE 得分",32,4294967295,800,"left",false,null,0,["display","cjk"]],
  ["button",20,84,160,48,"play","开始",4280568940,4294967295,20,8,null,true,["body","cjk"],600]
]}}
```

宿主只解析当前插件声明的别名。省略字体或指定的别名全部无法解析时，图层使用原有默认字体。其他插件可以复用相同的别名。

#### 舞台图集与曲绘

`page_canvas_v1` 的 `manifest.json` 可以在 `textures` 中声明最多 64 个 PNG 别名。每个文件最多 2 MiB，每边最多 4096 像素，全部图集的文件内容合计最多 12 MiB，解码面积合计最多 26 × 1024 × 1024 像素。相同路径只计算一次。宿主在打开页面时解码，页面关闭时释放。`track.hasArtwork` 表示当前歌曲有可用曲绘地址。

```json
{"textures":{"lane":"art/lane.png","keys":"art/keys.png"}}
```

`view.layers` 支持以下绘制命令，坐标基于 `view.size`。图层按提交顺序叠放。

| 图层 | 绘制规则 |
| --- | --- |
| `["sprites",图集别名,"over" 或 "add",四边形数组]` | 每个四边形为 `[u,v,宽,高,x0,y0,x1,y1,x2,y2,x3,y3]`。源矩形以图集像素计，目标顶点与源的左上、右上、右下、左下一一对应。可追加一个 `ARGB` 色值，再可追加四个顶点的 `1/w` 做透视投影。每批最多 2048 项。 |
| `["sprites",图集别名,混合方式,四边形数组,H]` | 以分开存储的原色和透明度绘制平面或透视精灵。源矩形使用原图宽高。PNG 的前 `H` 行存 RGB，后 `ceil(H/3)` 行的 R、G、B 依次存三行透明度。整张 PNG 使用不透明像素，透明边缘原有的颜色可以参与双线性采样。 |
| `["sprites",图集别名,混合方式,四边形数组,[原图宽,原图高,S]]` | 按相同的源坐标绘制分块去重的图集。原图按边长 `S`（1 至 64）切块，索引在 PNG 顶部按行排列，用 R、G 存大端 16 位块号。索引占 `ceil(ceil(原图宽/S) × ceil(原图高/S) / PNG宽)` 行。其下各块从左往右、从上往下排列。每块含原色的 `S+1` 行及独立打包的透明度，右侧与底部各多存一个相邻原图像素，原图边缘重复最后一个像素。每块宽 `S+1`，整张 PNG 的宽度为块宽的整数倍。 |
| `sprites` 裁切区域 | 颜色之后可追加 `"crop",左,上,右,下`。四个值均为原图内 0 到 1 的边界，目标顶点描述完整原图，源矩形定位裁切后的图集内容。视图可设置整数 `subpixelBits`（0 至 8）指定平面精灵和蒙版顶点在物理像素内的对齐精度，例如 4 表示 1/16 像素。 |
| `["glyphs",图集,采样方式,字形数组]` | 使用图集的透明度绘制字形，并按四个子像素采样点计算矩形的边缘覆盖率。`"over"` 采样字形透明度，`"straight"` 另行采样字形边界的颜色，用于带透明黑色边框的白色字形。每项为 `[源x,源y,源宽,源高,目标左,目标上,目标右,目标下,ARGB]`，颜色默认为白色，每层最多 512 项。 |
| `["artwork",x,y,宽,高,"current",透明度,垂直翻转,适配]` | 显示当前曲绘。默认等比例裁切。`"fill"` 将曲绘拉伸到指定边界。`"sampled"` 在相同边界内对原图的颜色和透明度分别插值，边缘与相邻的 `msaa4` 图层一起做四点采样。 |
| `["mappedArtwork",x,y,宽,高,底图,坐标图,左偏移,上偏移,透明底图]` | 把曲绘映射到底图的局部区域。相同曲绘和图集在页面内只合成一次。底图、坐标图和可选的透明底图均为清单别名，偏移以底图像素计。 |
| `["composite",底图,底图矩形,叠图,叠图矩形,H,底图亮度,叠图不透明度,曲绘映射,原图投影]` | 两个矩形均用 `[x,y,宽,高]` 表示。先双线性采样不透明底图，再混合叠图。叠图 PNG 的前 `H` 行存原始 RGB，后 `ceil(H/3)` 行的 R、G、B 依次存三行透明度。亮度和不透明度范围为 0 到 1。可选曲绘映射为 `[黑底图,坐标图,左偏移,上偏移,透明底图]`。可选原图投影分别为底图和叠图指定 `[原图宽,原图高,原图绘制宽,原图绘制高,裁切左,裁切上]`，单位为原图像素。绘制区域从原图左上角开始，宿主在物理像素空间对齐完整矩形后采样裁切内容。 |
| `["tileMasks",图集,索引行数,块边长,绘制项]` | 每项为 `[目标矩形,起始索引,原图宽,原图高,ARGB,不透明度]`。图集顶部按行排列的 RG 两通道存大端 16 位块号。下方从左至右、从上至下存方块，每块带一圈 1 像素采样边框，相邻三个块号依次使用同一块的 R、G、B 通道。支持以原分辨率绘制可着色的单通道蒙版，每层最多 256 项。 |
| `["ring",中心X,中心Y,半径,描边宽度,ARGB,边数,边缘渐隐宽度,"add" 或 "over"]` | 用 3 至 256 条边绘制闭合光圈，渐隐宽度可取零。 |

`glyphs` 的图集参数也可以是 `data:image/png;base64,` 开头的 PNG。宿主在显示视图前解码，连续视图引用相同内容时复用图像。每个视图最多包含 16 张内联蒙版，合计最多 2 × 1024 × 1024 像素，完整响应仍受 256 KiB 上限约束。随包提供的静态图集继续使用清单别名。

采用分平面或分块图集的 `sprites` 层可以在末尾追加数字 `4`。宿主按四个子像素采样点计算轴对齐矩形的边缘覆盖率，适用于随分数或血量增长的裁切边缘。普通四边形和透视精灵继续使用各自的三角形投影。

`sprites` 和 `ring` 层可在数组末尾追加 `"msaa4"`。相邻的此类图层共享每个物理像素的四个采样点，按提交顺序与底图分别混合后输出。键头端块与中段可用同一批次的相邻四边形绘制。使用图集内独立打包的图片时，四边形颜色后可追加 `"trim",左,上,右,下`，四个数表示保留的归一化源区域。覆盖率仍按完整四边形计算，采样到源区域以外时重复边缘像素。完整图片可指定 `0,0,1,1`。

`sprites` 默认沿右上到左下的对角线划分两个三角形。可在 `"msaa4"` 后追加 `"tl-br"`，改用左上到右下的对角线。四角经过像素对齐后，两个三角形分别插值纹理坐标，旋转的图标和星屑可据此指定素材使用的三角形顺序。

绘制同一张图片的局部时，`"trim"` 的边界可超出目标四边形的 `[0,1]`。源矩形仍指定图集内整张图片的采样边界。进度条或切片文字可由此在切口处读取相邻纹素，同时保留完整图片外缘的钳位效果。

`glyphs` 层的采样方式可选 `"straight-rgba8"`，用于曲名、署名等会叠到场景上的字形。字形可在 `ARGB` 后追加 `[原图集内的左坐标,上坐标,原图集宽,原图集高]`，使重新打包的字形复现原图集边缘的采样。连续的字形与四点采样图层按同一批次合成。

使用灰度加透明度 PNG 的字形图集可指定 `"coverage-ink-la8"`。将字形覆盖率写入灰度通道，将字形单元占据的区域写入透明度通道。宿主分别对这两个通道做双线性采样，因此字形边缘也能读到相邻单元的值。

坐标图分成尺寸相同的上下两层，像素必须不透明。两层的 R、G 分别是 U、V 的高、低字节。采样源像素的横坐标为 `floor(U × 源宽 / 65536)`，纵坐标同理。上层 B 存储红色通道贡献，范围为 0 至 255。下层 B 的高、低四位分别存储绿色和蓝色相对红色的增量，两者均加 8 编码。三个通道使用相同贡献时填 `0x88`。宿主将源颜色按贡献加到底图上，再按源像素透明度与透明底图混合。透明底图对应映射区大小，省略时沿用底图该区域。

## Linux 控制台插件

导入 [Lazer Linux 插件 ZIP](../examples/wasm/lazer.linux-1.1.0.zip)，点击插件行的终端图标，在控制台选择 CPU 和内存并启动。默认 1 核、512 MiB。手机和平板在终端上方显示特殊键栏，点亮 Ctrl 或 Alt 后可与下一个键组合，横向滑动可使用导航和编辑键。插件内含 128 MiB 的 Alpine Linux 3.23.8 ext4 系统盘。首次使用时初始化，随后按插件 ID 保留读写内容。原生版使用应用数据目录中的镜像文件，Web 版使用同源 IndexedDB。客机的 `/tmp` 和 `/run` 为临时目录。

API v1 的 `other` 类型 Wasm 插件可在清单里增加 `"consoleImage":"unkernel.wasm.gz"`。此文件在 ZIP 根目录，控制台引擎和上游内核版本配套，目前支持 `unkernel@0.3.0-261130-3ef745b` 的对应镜像。此二进制资源有独立的 6 MiB 上限。宿主在安装时验证镜像摘要，普通插件入口继续遵循 Wasm 模块本身的限制。可选的 `consoleDisk` 和 `consoleDiskSha256` 指定 ZIP 根目录的 `alpine.ext4.gz` 及其 SHA-256。压缩系统盘的独立额度为 6 MiB，展开后容量为 128 MiB。插件的 `describe` 返回控制台默认配置：

```json
{"providers":[],"console":{"engine":"unkernel-v1","cpus":1,"memoryMiB":512}}
```

核心数可选 1、2、4、8，内存可选 128、256、512、1024、2048 MiB。终端内嵌在插件管理的详情页。离开页面、停用或卸载插件时，宿主释放客机。Windows 使用 WebView2，Linux 使用 WebKitGTK，macOS 和 iOS 使用 WKWebView，Android 使用系统 WebView。原生端通过仅限本机的随机地址载入随应用打包的终端。Web 端使用同源 iframe 和 IndexedDB，需要 HTTPS 或 localhost。多核运行要求支持 JSPI、共享内存和嵌套 Worker 的引擎，并要求顶层页面和控制台响应启用跨源隔离。Vercel 打包配置已提供对应响应头；自托管可设置 `Cross-Origin-Opener-Policy: same-origin` 和 `Cross-Origin-Embedder-Policy: require-corp`。仅缺少多核能力时仍可使用单核。

控制台宿主资源源代码位于 `tool/wasm_console/`，在该目录运行 `npm ci` 和 `npm run build` 可重建 Flutter 资源。上游源码见 [pithings/unkernel](https://github.com/pithings/unkernel/tree/3ef745b)。

## 安装、启停和更新

- 导入时，宿主先检查包、编译并实例化模块，在临时实例中调用 `describe`。它必须返回 JSON 对象，且不含 `error`。预检实例随即销毁；不要依赖这个实例的全局变量继续存在。
- 新安装的插件默认启用。启用时创建运行实例，根据 `describe.providers` 注册音源；停用时关闭实例、移除音源，安装包仍保留。下次启动恢复安装状态，只启动已启用的插件。卸载则移除这个插件。
- 更新时导入具有相同 `id` 的新 ZIP。原来的启用或停用状态保留；预检失败不会替换旧包，新版本启动失败时回滚。开发时增加清单 `version`，方便在插件管理里确认当前版本。

## 清单和打包

示例 ZIP 的根目录只有两个文件：

```text
manifest.json     # UTF-8 JSON，见下方
main.wasm         # 已编译的 wasm32 二进制，不是 WAT、Base64 或源码
```

```json
{
  "id": "example.wasm.catalog",
  "name": "Wasm Pocket Catalog",
  "version": "1.0.0",
  "apiVersion": 1,
  "runtime": "wasm",
  "type": "gateway",
  "provider": "wasmdemo",
  "entry": "main.wasm",
  "capabilities": ["search"],
  "auth": []
}
```

[完整清单](../examples/wasm/catalog/manifest.json)还带有作者与描述。`runtime` 缺省仍表示 Lua；Wasm 包应显式写 `"runtime":"wasm"`。`entry` 指向包内的 `.wasm`，路径区分大小写，用 `/` 分隔。`permissions` 与 Lua 插件完全相同：`network`、`socket`、`socketServer`、`websocket`、`websocketServer`、`storage`、`filesystem`、`appearance`、`data`，需要哪项就声明哪项；未声明的宿主调用会失败。

## wasm32 调用约定（ABI v1）

使用核心 Wasm 模块。原生端在独立 Dart isolate 内执行；浏览器端在专用 Web Worker 内执行。两端交换同样的字节，不传递 Dart 对象、JS 对象或宿主句柄。

模块可以选择导入 `lazer.host_call` 使用宿主能力——和 Lua 插件是同一套实现、同一份权限校验：

```wat
(import "lazer" "host_call"
  (func $host_call (param i32 i32 i32 i32 i32 i32) (result i32)))
```

签名是 `(opPtr, opLen, argsPtr, argsLen, outPtr, outCapacity) -> written`：`op` 是 `host.*` 名字（`http`、`storage_get`、`add_setting`……），`args` 是 UTF-8 JSON 对象，宿主把回复 JSON 写进 `outPtr` 指向的缓冲区并返回字节数；`-1` 表示输出缓冲不足。调用是异步的，因此有导入的模块其导出函数会返回 Promise/Future（宿主运行时已处理，插件作者不用感知）。

主模块可通过 `lazer.host_call` 调用 `page_push`（参数 `{"id":"detail"}`）和 `page_pop`（参数 `{}`），需要 `permissions.navigation:true`。自有页 ID 来自 `add_page` 或 `describe.pages`。内置页仍用 `settings` 等短名，自有页重名时使用 `self:settings`。`pages` 继续列出本插件注册的页面。自有页的查找和返回都使用宿主记录的插件身份。

用 `lazer.host_call` 调用 `webview_open` 时，插件清单需包含 `"permissions": {"navigation": true, "network": ["music.example.com"]}`。以下是原生客户端的 `args` 示例。

```json
{
  "url": "https://music.example.com/player",
  "title": "播放器",
  "javaScript": true,
  "userAgent": "Player/2",
  "cookies": {"theme": "dark", "lang": "zh-TW"}
}
```

`value: true` 表示主窗口已接受导航。使用 `page_pop` 返回。每次打开使用独立的原生 WebView 存储。浏览器端请省略 `cookies` 和 `userAgent`。调用 `info` 查看 `features` 中的 `webview_open` 和 `webview_cookies`。详细限制见 [插件 WebView](lua-plugins.md#插件-webview)。

宿主回复固定为信封：

```json
{"ok":true,"value":<原样返回值>}
{"ok":false,"error":{"code":"plugin_error","message":"插件请求失败，请重试或更新插件。"}}
```

可用的 `host.*` 与 Lua 一致：`http`、`http_json`、`storage_get/set/keys/clear`、`file/files`、`crypto`、`drm`、`socket/socket_server`、`websocket/websocket_server`、`add_setting`、`add_page`/`page`/`pages`/`update_page` 等页面编辑、`add_player_menu_item`、`player_control/player_state/player_queue/player_track/player_lyrics/player_recent`、`colors/set_colors`、`permissions/request_permission`、`library/search/user/native`、`json_encode/json_decode`、`url_encode/url_decode`、`cookie_*`、`now`、`random_hex`、`sleep`、`log`、`resource`。权限规则完全按清单：网络域名、`storage`、`filesystem`、`data` scope 等与 Lua 相同；未声明的调用会得到 `ok:false`。

AES 加解密和 zlib 压缩、解压均使用 `op="crypto"`。例如传入 `{"operation":"zlib_deflate","input":"00ff80","inputEncoding":"hex"}`，取回复的 `value`，即为压缩后数据的 Base64。解压时传 `{"operation":"zlib_inflate","input":"<上一步的 value>","outputEncoding":"hex"}` 可取回 `00ff80`。AES 的 CBC/ECB 模式以及密钥、IV、明文和密文的编码见 [Lua 插件的 AES 与 zlib 参数表](lua-plugins.md#aes-与-zlib)。

浏览器端使用 `WebAssembly.Suspending`（JSPI）挂起有宿主调用的模块，Chrome 137+ / Edge 137+ 已支持；不支持 JSPI 的浏览器只能运行无导入的纯计算模块。

没有导入的模块保持纯计算，与上文一致。


| 必须导出 | 含义 |
| --- | --- |
| `memory` | 模块自己定义的非共享 wasm32 线性内存，只能有一个；显式声明最大页数。 |
| `lazer_alloc(size: i32) -> i32` | 为这次请求准备 `size` 字节，返回模块内的输入起始偏移。 |
| `lazer_call(ptr: i32, len: i32) -> i32` | 读取 `[ptr, ptr + len)` 的严格 UTF-8 JSON，返回结果的起始偏移。 |
| `lazer_result_len() -> i32` | 返回最近一次结果的 UTF-8 **字节数**，不计终止符。结果至少一个字节。 |

一次调用的顺序是 **编码请求 → alloc → 复制入 memory → call → result_len → 复制结果 → 解码 JSON**。两个缓冲区都由模块拥有，可在调用之间复用；宿主不调用 `free`。长度不是字符数，输入也不是以 NUL 结尾的 C 字符串。**指针 `0` 合法，负指针或负长度无效**；每次 guest 函数返回后都应重新取得内存视图再做边界检查，因为模块可能使内存增长。零字节不是 JSON：没有会话请返回 4 个字节的 `null`，没有曲目请返回 `[]` 或约定的空结果对象。

请求固定为 `{"operation":字符串,"args":对象}`。例如：

```json
{"operation":"search","args":{"platform":"wasmdemo","query":"orbit","limit":1,"offset":0}}
```

结果是网关操作本身的 JSON 值；不要套 `{"ok":true,"result":...}` 或再次编码成 JSON 字符串。下面是省略可选歌曲字段后的有效回复：

```json
{"songs":[{"id":"orbit","title":"Quiet Orbit"}],"albums":[],"artists":[],"playlists":[]}
```

| 示例操作 | 参数和实际结果 |
| --- | --- |
| `describe` | 返回 `{ "providers": [{ "id":"wasmdemo", "name":"Wasm Pocket Catalog", "auth":[], "capabilities":["search"] }] }`。 |
| `search` | 匹配曲名、译名、ID 或歌手；ASCII 不区分大小写。`offset` 从 0 开始，`limit` 限制返回数；先过滤，再分页。 |
| `song` | `{"id":"harbor"}` 或 `{"id":"orbit"}` 返回对应歌曲对象；未知 ID 返回 `{"error":{"code":404,"message":"Unknown track id"}}`。 |
| `stream` | 同一个 ID 返回 `{url, contentType, suffix, bitRate, size}`；`url` 以 `data:audio/wav;base64,` 开头，`size` 是 WAV 原始字节数。只有一种质量。 |

Wasm 插件的 `stream.url` 只接受绝对 `http(s)` 地址（不带用户名密码）或 `data:audio/*` 内联音频；`file:`、相对路径和本地绝对路径会被拒绝。这是 Wasm 与 Lua 的边界差异：Lua 插件沿用旧的嵌入路径，Wasm 模块读不到宿主机文件。
| `session` / `logout` | 分别返回 `null` / `true`；示例没有账号和持久状态。 |

## 自定义服务器与导出

原生端的 WASM 插件可在清单中声明 `"permissions":{"userEndpoints":true}`，然后调用 `endpoint_http`。宿主在首次访问每个源时显示协议、主机和端口，请求用户授权。授权随实例关闭而失效。接口支持用户授权的 HTTP 和 HTTPS 源，包括 localhost，每个实例最多 8 个源，不跟随重定向。安装预检期间不能访问这些服务器。

`endpoint_http` 接收 `{url,method,headers,body,encoding}`，返回 `{status,headers,body}`。方法可选 GET 或 POST。`encoding:"base64"` 对请求体和响应体都使用 Base64，缺省交换 UTF-8 文本。二进制 AES 可用 `crypto` 的 `plainEncoding:"base64"` 表示明文字节。用户点击页面控件发起请求时，等待服务器连接或授权的时间单独计时，整个操作仍有三分钟墙钟上限。已声明自定义服务器的原生插件可在这一交互中使用每步 15 秒的执行预算。返回 `{"continuePageEvent":true}` 可分段处理，宿主串行调用 `page_continue({page,id})`，最多 256 步，期间不穿插其他事件。

插件页面支持以下交互控件：

| 类型 | 用户操作与模块响应 |
| --- | --- |
| `secret_field` | 打开单行遮挡输入框，确认后触发 `page_event`。控件不保留输入值。 |
| `qr_input` | 用户选择图片，由宿主识别二维码，向 `page_event` 传入解码后的文本。 |
| `copy_text` | 点击后依次调用 `page_copy({page,id,part,version})`。从第 0 段开始，模块返回 `{text,version,done}`，版本须保持一致。成功读完整份文本后才写入剪贴板，最多 512 段、4 Mi 个 UTF-16 码元。 |
| `export_image` | 点击后调用 `page_image({page,id})`，返回 `{width,height,layers}`。宿主生成 PNG 并展示预览，用户选择保存。 |

图像逻辑尺寸每边最多 2048 像素，`pixelRatio` 可选 1 或 2，PNG 按对应倍率输出，每幅最多 512 层。从前往后列出的图层依次绘制。公共坐标是 `x,y,w,h`。文字层使用 `text,size`，单行超宽显示省略号。圆角矩形使用 `fill`（六位 RGB）和 `radius`。图片层使用 `asset` 指向插件包中包含 Base64 图像的文本资源。远程缩略图用 `url` 指定，最多 64 个。原生宿主只访问清单 `permissions.network` 中声明的 HTTPS 域名，并检查插件管理中的网络授权。这些缩略图请求不携带账号 Cookie。

## 大小和时间限制

| 检查项 | 上限 |
| --- | --- |
| 插件 ZIP / 解压后总量 | 不设通用总量上限 |
| 文件数 | 最多 256 个文件 |
| Wasm 代码（入口模块和 `view.wasm` 分别计算） | 每个模块的函数体合计最多 2 MiB（2,097,152 字节），含局部变量声明和指令。函数体长度字段、段头、数据段和自定义段均计入模块总量。 |
| 完整 `.wasm` 文件 | 总量最多 3.5 MiB。仅当文件超过 2 MiB 时，函数体以外的字节合计须在 1.5 MiB 以内。 |
| `manifest.json` | 最多 2 MiB |
| 其他包内文件 | 没有通用单文件上限；控制台镜像 `unkernel.wasm.gz` 最多 6 MiB。 |
| 单次请求 / 单次结果 | 各 256 KiB，按 UTF-8 字节计算 |
| 线性内存 | 最大 256 页，每页 65,536 字节（共 16 MiB）；缺少显式最大值也会失败 |
| 函数表（如使用） | 必须声明有限最大值，最多 4,096 项 |
| 初始化 / 每次执行 | 默认 10 秒冷启动、3 秒单次调用（墙钟时间，调用方可缩短） |

超时或 Wasm trap 会终止这次实例。返回失败后不要再持有它的任何指针。示例选择标量 MVP 指令、16 页固定内存（1 MiB）和 5 项固定函数表；搜索、分页和 WAV 预览都在这些限制内。

## 重建和核验

业务入口是 [main.zig](../examples/wasm/catalog/main.zig)，使用 Zig 标准库解析、生成 JSON；[preview.zig](../examples/wasm/catalog/preview.zig) 在编译时合成两段单声道 8 kHz PCM。源文件不依赖系统 C 库、WASI 或远端音源。

在仓库根目录运行以下命令；**只导入插件的用户无需执行**。

```sh
# 1. 仅验证收到的模块：Node.js 18+，不安装任何 npm 依赖。
node examples/wasm/verify.mjs

# 2. 原样复现已发布的两个文件：需要 Python 3 和 PATH 中的 Zig 0.13.0。
#    --check 在临时目录重建并逐字节比较，不会覆盖仓库产物。
python examples/wasm/build.py --check

# 3. 修改源码后更新模块和 ZIP；随后再次运行上面的 Node 验证。
python examples/wasm/build.py
```

[构建脚本](../examples/wasm/build.py)固定了目标 `wasm32-freestanding`、CPU `mvp`、导出列表和内存上下限；编译器不在 PATH 时可传 `--zig <可执行文件>`。ZIP 使用固定顺序、时间戳和文件属性，不压缩。同一份源码及指定版本的编译器可对照以下 SHA-256：

```text
df44fd8c50974a861bfcf3608cb27301a8d62e54e2d2ff78b828f46383196fe8  main.wasm
eb9f3247c9ece10bbe34f869d8728fa68c8859ddcfc4d35966958d6d9c43a4df  example.wasm.catalog-1.0.0.zip
```

[验证脚本](../examples/wasm/verify.mjs)在 Node.js 中实例化模块，检查导出与内存上限，执行搜索、Unicode 转义、分页、单曲、音频解析和错误路径。上面哈希对应的模块还通过了 Windows 原生 Dart isolate（Wasd 0.6.2）和 Chrome Web Worker 的宿主调用测试：两端都返回了正确的平台描述、两种查询结果、WAV 数据和 `null` 会话。这些测试验证插件执行，不覆盖设备音频播放。

## WASM 界面主题

清单使用 `"type":"theme"`、`"runtime":"wasm"`，可省略 `provider`。模块响应 `describe` 时返回 `{"providers":[],"theme":true}`，响应 `theme` 时返回含 `theme` 和可选 `layout` 的对象。主题的稳定标识和显示名称放在 `theme.id`、`theme.name`。导入并启用后，在 **设置 → 界面与布局 → 外观 → 主题风格** 选择主题。提供静态外观无需宿主权限。

| 可选字段 | 客户端行为 |
| --- | --- |
| `theme.elements.colors.actionFill` | 主要按钮、播放栏播放键和当前导航项的填充色。文字与图标自动取对比色。`accent` 可单独指定链接和图标颜色。 |
| `theme.elements.colors.iconTileFill` | 列表图标和账户头像占位的纯色底，图标或首字自动取对比色。 |
| `theme.elements.controlCut` | 标准按钮、侧栏项目和底部导航选中色块的右下切角，范围 0–16 逻辑像素，0 沿用原形状。 |
| `theme.elements.headingLabels` | 以宿主原始标题为键的字符串表，如 `{"资料库":"// LIBRARY"}`。在共享页面和分区标题上方显示；读屏使用本地化主标题。最多读取 96 项，键最长 80、值最长 64 个 UTF-16 码元。 |
| `theme.elements.springControls` | 默认 `true`。设为 `false` 可关闭公共按钮的按压缩放，并将底部切页改为无回弹过渡。 |
| `theme.elements.trackDividers` | 设为 `true` 时，曲目列表按行绘制细分隔线，并在当前曲目前加标记。 |
| `theme.elements.emptyStateHatch` | 设为 `true` 时，公共空状态的图标使用方形斜纹背景。 |
| `layout.showLibraryCounts` | 设为 `true` 时，音乐库显示设备可用歌曲数、当前歌单数和最近播放列表长度。数据由宿主绘制。 |

两项颜色字段也接受 `theme.elements.darkColors` 中的独立深色值。新版客户端随附 Saira 宽体字体供标题标签和音乐库数字使用；用户设置的系统或导入字体优先。缺省字段沿用宿主原有外观。

## 排查

| 现象 | 检查 |
| --- | --- |
| 导入时报告清单、入口或格式无效 | 确认客户端带有 Wasm 支持，导入的是发布 ZIP。核对根清单、`runtime`、`entry` 与模块或资源限制；真正的二进制以十六进制 `00 61 73 6d 01 00 00 00` 开头。 |
| 在独立 WebAssembly 引擎里通过，导入仍失败 | 检查是否导入了 `wasi_snapshot_preview1`、`env.*` 等其它模块；本运行时只接受 `lazer.host_call` 一个导入。核对三个函数签名、`memory` 名字和内存/表的显式最大值，确认 `describe` 返回对象。 |
| 音源没有出现，或搜索结果不对 | 在插件管理中检查启用状态，重新选择 **Wasm Pocket Catalog**；搜索 `harbor` 或 `orbit`。更新失败时检查实际安装版本。 |
| 调用报告非法 UTF-8、越界或超时 | 按 UTF-8 字节数而不是字符数分配/报告长度；结果返回 JSON 本身。先用 `session → null` 验证字节边界，再检查循环、数据量和分页。 |
| 浏览器启动失败 | 检查站点是否发布了随客户端构建的 Wasm Worker，以及浏览器是否拦截了 Worker 或 WebAssembly 编译；不需要把宿主 Worker 放入插件 ZIP。 |
