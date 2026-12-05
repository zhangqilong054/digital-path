## 关卡池：常驻 5 张已校验棋盘，取一张立即在后台补一张。
##
## 数据来源两层：
##   1) backlog —— 离线预生成池（data/levels-pool.json + data/levels.json），秒取，保证不卡
##   2) 后台线程 —— backlog 不够时用 generator.gd 实时生成并校验唯一解
##
## 线程约定：只有 _worker() 跑在子线程；_ready / _backlog / _pending 只在主线程读写，
## 子线程仅通过 _mutex 保护的 _pending 交付结果。所有公开方法都必须在主线程调用。

extends RefCounted

const Generator = preload("res://scripts/core/generator.gd")

const POOL_SIZE := 5

var _ready: Array = []      # 就绪棋盘（主线程独占）
var _backlog: Array = []    # 离线预生成关卡（主线程独占）
var _pending: Array = []    # 子线程产出，待搬入 _ready
var _mutex := Mutex.new()
var _thread: Thread = null
var _stop: bool = false

var _w: int = 10
var _h: int = 10
var _clues_target: int = 60
var _target_difficulty: int = 0
var _generated: int = 0


## target_difficulty > 0 时后台生成会评估多个候选并挑最接近目标档位的棋盘。
func setup(w: int, h: int, clues_target: int, backlog: Array, target_difficulty: int = 0) -> void:
	_w = w
	_h = h
	_clues_target = clues_target
	_target_difficulty = target_difficulty
	_backlog = backlog.duplicate()
	_backlog.shuffle()
	_fill_from_backlog()
	_maybe_start_worker()


## 池中当前可取的棋盘数
func count() -> int:
	return _ready.size()


## 后台已生成、尚未入池的数量
func pending_count() -> int:
	_mutex.lock()
	var n: int = _pending.size()
	_mutex.unlock()
	return n


## 已实时生成的关卡数（用于统计/回归）
func generated_count() -> int:
	return _generated


## 取一张棋盘；池空时用预生成池兜底，再空则返回空字典由调用方随机抽。
func take() -> Dictionary:
	_poll()
	var lv: Dictionary = {}
	if not _ready.is_empty():
		lv = _ready.pop_front()
	_pump()
	return lv


## 主线程轮询：把子线程结果搬进池，必要时续开线程。可每帧调用，开销很小。
func poll() -> void:
	_poll()
	_pump()


## 退出时停止线程，避免对象泄漏
func stop() -> void:
	_stop = true
	if _thread != null:
		_thread.wait_to_finish()
		_thread = null


# ---------- 内部 ----------

func _fill_from_backlog() -> void:
	while _ready.size() < POOL_SIZE and not _backlog.is_empty():
		var lv: Variant = _backlog.pop_front()
		if typeof(lv) == TYPE_DICTIONARY:
			_ready.append(lv)


func _pump() -> void:
	if _ready.size() < POOL_SIZE:
		_fill_from_backlog()
	if _ready.size() < POOL_SIZE:
		_maybe_start_worker()


func _poll() -> void:
	if _thread == null:
		return
	_mutex.lock()
	var done: Array = _pending
	_pending = []
	var alive: bool = _thread.is_alive()
	_mutex.unlock()
	for lv in done:
		if typeof(lv) != TYPE_DICTIONARY:
			continue
		_generated += 1
		if _ready.size() < POOL_SIZE:
			_ready.append(lv)
		else:
			_backlog.append(lv)
	if not alive:
		_thread.wait_to_finish()
		_thread = null


func _maybe_start_worker() -> void:
	if _thread != null or _stop:
		return
	if _ready.size() >= POOL_SIZE:
		return
	_thread = Thread.new()
	var err: int = _thread.start(Callable(self, "_worker"))
	if err != OK:
		_thread = null


func _worker() -> void:
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	var lv: Dictionary = Generator.generate_level(_w, _h, _clues_target, rng, {}, _target_difficulty)
	if _stop or lv.is_empty():
		return
	_mutex.lock()
	_pending.append(lv)
	_mutex.unlock()
