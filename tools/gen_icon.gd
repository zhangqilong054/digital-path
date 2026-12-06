## 图标生成工具（仅开发用，不进游戏逻辑）
##
## 单一来源是 res://icon.svg。本脚本把它光栅化成多尺寸并封装成 icon.ico
## （Godot 没有 ICO 写入 API，但 ICO 自 Vista 起允许直接内嵌 PNG 载荷，所以自己拼容器即可）。
## 顺带生成 docs/screenshots/icon-sizes.png 用于肉眼核对小尺寸可辨性。
##
## 运行：
##   Godot.console.exe --headless --path . --script res://tools/gen_icon.gd
##
## 产物：
##   icon.ico                          Windows 导出用（16/32/48/64/128/256）
##   assets/brand/splash.png           启动画面（引擎只认 PNG，SVG 源在 splash.svg）
##   docs/screenshots/icon-sizes.png   16–256 的并排预览

extends SceneTree

const SIZES := [256, 128, 64, 48, 32, 16]
const ICO_PATH := "res://icon.ico"
const SPLASH_SRC := "res://assets/brand/splash.svg"
const SPLASH_PNG := "res://assets/brand/splash.png"
const PREVIEW_PATH := "res://docs/screenshots/icon-sizes.png"
const PREVIEW_BG := Color("#F5EFE2")


func _initialize() -> void:
	var svg: String = FileAccess.get_file_as_string("res://icon.svg")
	if svg.is_empty():
		push_error("[gen_icon] icon.svg 读取失败")
		quit(1)
		return
	var base := Image.new()
	var err: int = base.load_svg_from_string(svg, 1.0)
	if err != OK:
		push_error("[gen_icon] SVG 光栅化失败，错误码 %d" % err)
		quit(1)
		return
	base.convert(Image.FORMAT_RGBA8)
	print("[gen_icon] 源图 %d×%d" % [base.get_width(), base.get_height()])

	var pngs: Array[PackedByteArray] = []
	var images: Array[Image] = []
	for s in SIZES:
		var img: Image = base.duplicate()
		img.resize(int(s), int(s), Image.INTERPOLATE_LANCZOS)
		images.append(img)
		pngs.append(img.save_png_to_buffer())

	var ico: PackedByteArray = _build_ico(pngs)
	if ico.is_empty():
		quit(1)
		return
	var f := FileAccess.open(ICO_PATH, FileAccess.WRITE)
	if f == null:
		push_error("[gen_icon] 写 %s 失败" % ICO_PATH)
		quit(1)
		return
	f.store_buffer(ico)
	f.close()
	print("[gen_icon] 已写 %s（%d 字节，%d 个尺寸：%s）"
		% [ICO_PATH, ico.size(), SIZES.size(), str(SIZES)])

	if not _verify_ico(ico):
		quit(1)
		return
	_write_preview(images)
	_write_splash()
	quit(0)


## 启动画面：project.godot 的 boot_splash/image 只接受 PNG（引擎会明确拒绝 SVG），
## 所以这里把 splash.svg 光栅化一份。改图形只改 SVG，PNG 是产物，不要手改。
func _write_splash() -> void:
	var svg: String = FileAccess.get_file_as_string(SPLASH_SRC)
	if svg.is_empty():
		push_error("[gen_icon] %s 读取失败" % SPLASH_SRC)
		return
	var img := Image.new()
	if img.load_svg_from_string(svg, 1.0) != OK:
		push_error("[gen_icon] splash.svg 光栅化失败")
		return
	img.convert(Image.FORMAT_RGBA8)
	var err: int = img.save_png(SPLASH_PNG)
	if err != OK:
		push_error("[gen_icon] 写 %s 失败：%d" % [SPLASH_PNG, err])
		return
	print("[gen_icon] 已写 %s（%d×%d）" % [SPLASH_PNG, img.get_width(), img.get_height()])


## 自校验：回读自己写出的容器，逐条解码 PNG 载荷并核对尺寸。
## 只验结构不够——目录里的字节数和实际载荷错位照样是坏文件。
func _verify_ico(ico: PackedByteArray) -> bool:
	var n: int = ico.decode_u16(4)
	if ico.decode_u16(0) != 0 or ico.decode_u16(2) != 1:
		push_error("[gen_icon] ICO 头部非法")
		return false
	if n != SIZES.size():
		push_error("[gen_icon] ICO 条目数 %d 与预期 %d 不符" % [n, SIZES.size()])
		return false
	for i in range(n):
		var o: int = 6 + 16 * i
		var declared: int = int(ico.decode_u8(o))
		if declared == 0:
			declared = 256
		var size: int = int(ico.decode_u32(o + 8))
		var off: int = int(ico.decode_u32(o + 12))
		if off + size > ico.size():
			push_error("[gen_icon] 第 %d 条越界：%d+%d > %d" % [i, off, size, ico.size()])
			return false
		var payload: PackedByteArray = ico.slice(off, off + size)
		var img := Image.new()
		if img.load_png_from_buffer(payload) != OK:
			push_error("[gen_icon] 第 %d 条 PNG 解码失败" % i)
			return false
		if img.get_width() != declared or img.get_height() != declared:
			push_error("[gen_icon] 第 %d 条尺寸不符：目录 %d，载荷 %d×%d"
				% [i, declared, img.get_width(), img.get_height()])
			return false
	print("[gen_icon] 自校验通过：%d 条全部可解码且尺寸一致" % n)
	return true


## ICO 容器：6 字节头 + n×16 字节目录 + 顺序拼接的 PNG 载荷
## 尺寸 256 在目录里写 0（单字节装不下 256），这是格式规定的写法
func _build_ico(pngs: Array[PackedByteArray]) -> PackedByteArray:
	var n: int = pngs.size()
	var head := PackedByteArray()
	head.resize(6)
	head.encode_u16(0, 0)   # reserved
	head.encode_u16(2, 1)   # type = icon
	head.encode_u16(4, n)   # count

	var dir := PackedByteArray()
	dir.resize(16 * n)
	var body := PackedByteArray()
	var offset: int = 6 + 16 * n
	for i in range(n):
		var s: int = int(SIZES[i])
		var data: PackedByteArray = pngs[i]
		if data.size() < 8 or data[0] != 0x89 or data[1] != 0x50:
			push_error("[gen_icon] 第 %d 张不是 PNG" % i)
			return PackedByteArray()
		var o: int = i * 16
		var dim: int = 0 if s >= 256 else s
		dir.encode_u8(o + 0, dim)     # width
		dir.encode_u8(o + 1, dim)     # height
		dir.encode_u8(o + 2, 0)       # 调色板数
		dir.encode_u8(o + 3, 0)       # reserved
		dir.encode_u16(o + 4, 1)      # planes
		dir.encode_u16(o + 6, 32)     # 位深
		dir.encode_u32(o + 8, data.size())
		dir.encode_u32(o + 12, offset)
		offset += data.size()
		body.append_array(data)

	var out := PackedByteArray()
	out.append_array(head)
	out.append_array(dir)
	out.append_array(body)
	return out


## 小尺寸并排预览：图标缩到 16px 还能不能认出「折线 + 节点」，只能靠眼睛判断
func _write_preview(images: Array[Image]) -> void:
	var gap: int = 24
	var w: int = gap
	for img in images:
		w += img.get_width() + gap
	var h: int = 256 + gap * 2
	var canvas := Image.create(w, h, false, Image.FORMAT_RGBA8)
	canvas.fill(PREVIEW_BG)
	var x: int = gap
	for img in images:
		var y: int = (h - img.get_height()) / 2
		# 必须用 blend_rect：blit_rect 是原样拷贝 RGBA，图标圆角外的 alpha=0 会写成透明黑，
		# 看图时被合成成白方块，看起来像图标带了白底。
		canvas.blend_rect(img, Rect2i(0, 0, img.get_width(), img.get_height()), Vector2i(x, y))
		x += img.get_width() + gap
	var err: int = canvas.save_png(PREVIEW_PATH)
	if err != OK:
		push_error("[gen_icon] 预览图写入失败：%d" % err)
		return
	print("[gen_icon] 已写 %s（%d×%d）" % [PREVIEW_PATH, w, h])
