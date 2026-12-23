extends RefCounted
class_name MMDeviceResources

# Текстуры и шейдеры могут пережить сцену. При удалении они только возвращают
# RID в общий список, без обращения к дереву или к уничтоженному устройству.
var _mutex := Mutex.new()
var _live : Dictionary[RID, bool] = {}
var _pending : Array[RID] = []

func track(rid : RID) -> void:
	if rid.is_valid():
		_mutex.lock()
		_live[rid] = true
		_mutex.unlock()

func retire(rid : RID) -> void:
	_mutex.lock()
	if _live.erase(rid):
		_pending.append(rid)
	_mutex.unlock()

# Вызывается в потоке устройства между операциями и перед остановкой.
func collect(rd : RenderingDevice, release_all : bool = false) -> void:
	_mutex.lock()
	var released := _pending
	_pending = []
	if release_all:
		released.append_array(_live.keys())
		_live.clear()
	_mutex.unlock()
	for rid in released:
		rd.free_rid(rid)
