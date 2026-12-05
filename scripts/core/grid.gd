## 网格数学（纯函数，无节点依赖）
##
## 从 board.gd 抽出：棋盘几何与八方向邻接是多个模块的公共依赖
## （求解器、生成器、关卡校验、难度评价、渲染），不应逼它们依赖整个棋盘状态机。
## 坐标约定：格子下标 c = y * w + x（行主序），x 向右、y 向下。

extends RefCounted


## 邻接表：Dictionary[int, PackedInt32Array]，key 为格子下标，value 为八方向邻居。
## 用字典而非 Array 的两点理由：①「格 → 邻居」本就是映射，越界查询返回空表而不是报错；
## ② 内层用 PackedInt32Array，100 格共 100 个小对象，比 Array[Mixed] 省一半内存且迭代更快。
static func build_grid(w: int, h: int) -> Dictionary:
	var nb: Dictionary = {}
	for y in range(h):
		for x in range(w):
			var list := PackedInt32Array()
			for dy in range(-1, 2):
				for dx in range(-1, 2):
					if dx == 0 and dy == 0:
						continue
					var nx: int = x + dx
					var ny: int = y + dy
					if nx < 0 or nx >= w or ny < 0 or ny >= h:
						continue
					list.append(ny * w + nx)
			nb[y * w + x] = list
	return {"w": w, "h": h, "n": w * h, "nb": nb}


## 取邻居表；越界或非法下标返回空表（不抛错，调用方不必先判边界）。
static func neighbors(grid: Dictionary, c: int) -> PackedInt32Array:
	var nb: Dictionary = grid["nb"]
	if not nb.has(c):
		return PackedInt32Array()
	return nb[c]


## 是否八方向相邻；越界下标恒为 false。
static func has_edge(grid: Dictionary, a: int, b: int) -> bool:
	return b in neighbors(grid, a)


static func x_of(grid: Dictionary, c: int) -> int:
	return c % int(grid["w"])


static func y_of(grid: Dictionary, c: int) -> int:
	return floori(float(c) / float(int(grid["w"])))


static func cell_of(grid: Dictionary, x: int, y: int) -> int:
	return y * int(grid["w"]) + x


static func cheb(grid: Dictionary, a: int, b: int) -> int:
	var dx: int = absi(x_of(grid, a) - x_of(grid, b))
	var dy: int = absi(y_of(grid, a) - y_of(grid, b))
	return maxi(dx, dy)


static func are_adjacent(grid: Dictionary, a: int, b: int) -> bool:
	return cheb(grid, a, b) == 1


## 严格整数判定：JSON 里 2.0 算整数，2.5 / "3" / true 都不算。
static func is_integer(v: Variant) -> bool:
	if typeof(v) == TYPE_INT:
		return true
	if typeof(v) == TYPE_FLOAT:
		return is_finite(v) and floorf(v) == v
	return false
