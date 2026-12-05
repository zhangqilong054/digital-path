## 钥匙 / 锁派生（纯逻辑，无节点依赖）
##
## 都落在开局空格上：钥匙解序早于锁，且用最远点采样保证分散。
## 关卡数据显式给出 keys/lock 时以数据为准（levels.gd 会先校验）。

extends RefCounted

const Grid = preload("res://scripts/core/grid.gd")


static func derive(level: Dictionary, grid: Dictionary = {}) -> Dictionary:
	if level.has("keys") and level.has("lock"):
		var given: Array = level["keys"]
		if given.size() == 3 and typeof(level["lock"]) in [TYPE_INT, TYPE_FLOAT]:
			return {"keys": [int(given[0]), int(given[1]), int(given[2])], "lock": int(level["lock"])}

	var clues: Array = level["clues"]
	var solution: Array = level["solution"]
	var n: int = clues.size()
	var gg: Dictionary = grid
	if gg.is_empty():
		gg = Grid.build_grid(int(round(sqrt(n))), int(round(sqrt(n))))
	var empties: Array[int] = []
	for c in range(n):
		if int(clues[c]) == 0:
			empties.append(c)
	if empties.is_empty():
		return {"keys": [], "lock": -1}

	# 按该格应填的数字排序
	empties.sort_custom(func(a, b): return int(solution[a]) < int(solution[b]))
	if empties.size() <= 3:
		return {"keys": empties.duplicate(), "lock": empties[empties.size() - 1]}

	var min_dist := func(c: int, arr: Array) -> int:
		var m: int = 1000000
		for x in arr:
			var d: int = Grid.cheb(gg, c, int(x))
			if d < m:
				m = d
		return m

	var cut: int = maxi(3, int(floor(empties.size() * 0.6)))
	var key_pool: Array = empties.slice(0, cut)
	var lock_pool: Array = empties.slice(cut)
	var key_cells: Array[int] = [key_pool[0]]
	while key_cells.size() < 3:
		var best: int = -1
		var best_d: int = -1
		for c in key_pool:
			if key_cells.has(c):
				continue
			var d: int = min_dist.call(int(c), key_cells)
			if d > best_d:
				best_d = d
				best = int(c)
		if best < 0:
			break
		key_cells.append(best)

	var lock_cell: int = int(lock_pool[0]) if lock_pool.size() > 0 else int(empties[empties.size() - 1])
	var lock_d: int = -1
	for c in lock_pool:
		var d: int = min_dist.call(int(c), key_cells)
		if d > lock_d:
			lock_d = d
			lock_cell = int(c)
	return {"keys": key_cells, "lock": lock_cell}
