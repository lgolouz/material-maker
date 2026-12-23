@tool
extends Node

var common_shader : String

var global_parameters : Dictionary = {}


const total_renderers = 1
var free_renderers = []

var max_renderers : int = 1
var renderers_enabled : bool = true
var max_viewport_size : int = 2048

var max_buffer_size = 0

var shader_error_handler


signal free_renderer()
signal free_rendering_device
signal rendering_device_initialization_finished

var rendering_device_pending : bool = true


func _ready() -> void:
	shader_error_handler = load("res://addons/material_maker/engine/shader_error_handler.gd").new()
	common_shader = "varying float elapsed_time;\nvoid vertex() {\n\telapsed_time = TIME;\n}\n"
	common_shader += preload("res://addons/material_maker/shader_functions.tres").text
	for i in total_renderers:
		var renderer = preload("res://addons/material_maker/engine/renderer.tscn").instantiate()
		add_child(renderer)
		free_renderers.append(renderer)
	await initialize_rendering_thread()
	rendering_device_pending = false
	rendering_device_initialization_finished.emit()

func wait_for_rendering_device() -> bool:
	# При синхронном запуске сигнал уже мог пройти до загрузки основной сцены.
	if rendering_device_pending:
		await rendering_device_initialization_finished
	return rendering_device != null
	
# Global parameters

func get_global_parameters():
	return global_parameters.keys()

func get_global_parameter(n : String):
	if global_parameters.has(n):
		return global_parameters[n]
	else:
		return null

func set_global_parameter(n : String, value):
	global_parameters[n] = value
	mm_deps.dependency_update("mm_global_"+n, value)

func get_global_parameter_declaration(n : String) -> String:
	if global_parameters.has(n):
		return "uniform float mm_global_"+n+" = "+str(global_parameters[n])
	return ""

# General_purpose shader functions

func generate_shader(src_code : MMGenBase.ShaderCode) -> String:
	var code
	code = "shader_type canvas_item;\n"
	code += "render_mode blend_disabled, unshaded;\n"
	code += common_shader
	code += "\n"
	code += src_code.get_globals_string()
	var shader_code = ""
	shader_code += src_code.uniforms_as_strings()
	shader_code += "\n"
	if src_code.defs != "":
		shader_code += src_code.defs
		shader_code += "\n"
	shader_code += "\nuniform float mm_chunk_size = 1.0;\n"
	shader_code += "\nuniform vec2 mm_chunk_offset = vec2(0.0);\n"
	shader_code += "\nuniform float variation = 0.0;\n"
	shader_code += "\nvoid fragment() {\n"
	shader_code += "float _seed_variation_ = variation;\n"
	shader_code += "vec4 _controlled_variation_ = vec4(0.0);\n"
	shader_code += "vec2 uv = mm_chunk_offset+mm_chunk_size*UV;\n"
	if src_code.code != "":
		shader_code += src_code.code
		shader_code += "\n"
	if src_code.output_values.has("rgba"):
		shader_code += "COLOR = "+src_code.output_values.rgba+";\n"
	else:
		shader_code += "COLOR = vec4(1.0, 0.0, 0.0, 1.0);\n"
	shader_code += "}\n"
	#print("GENERATED SHADER:\n"+shader_code)
	code += shader_code
	return code

# Renderer request and management
func enable_renderers(b : bool) -> void:
	if b != renderers_enabled:
		renderers_enabled = b
		if renderers_enabled:
			free_renderer.emit()
			free_rendering_device.emit()

func request(object : Object) -> Object:
	while !renderers_enabled or free_renderers.size() <= total_renderers - max_renderers:
		await self.free_renderer
	if ! is_instance_valid(object) or ! object.is_inside_tree():
		return null
	var renderer = free_renderers.pop_back()
	return renderer.request(object)

func release(renderer : Object) -> void:
	free_renderers.append(renderer)
	free_renderer.emit()


# rendering thread

# При импорте Godot перезагружает этот @tool-скрипт. Поток может пережить
# перезагрузку и обратиться к уже сброшенному мьютексу. В редакторе
# выполняем задания в основном потоке, в приложении используем отдельный.
var render_in_separate_thread : bool = not Engine.is_editor_hint()
var rendering_thread : Thread
var rendering_mutex : Mutex
var rendering_semaphore : Semaphore
var rendering_callable : Callable
var rendering_parameters : Array
var rendering_return_value
var rendering_thread_running : bool
var rendering_thread_working : bool = false
var rendering_device : RenderingDevice
var device_resources := MMDeviceResources.new()
var rendering_device_user = null

func thread_loop():
	while true:
		rendering_semaphore.wait()
		rendering_mutex.lock()
		var running : bool = rendering_thread_running
		if not running:
			rendering_mutex.unlock()
			break
		var rv = rendering_callable.callv(rendering_parameters)
		if rendering_device != null:
			device_resources.collect(rendering_device)
		rendering_return_value = rv
		rendering_thread_running = false
		rendering_mutex.unlock()
	destroy_rendering_device()

func thread_run(c : Callable, p : Array = []):
	if render_in_separate_thread:
		while rendering_thread_working and is_inside_tree():
			await get_tree().process_frame
		if rendering_thread == null or not is_inside_tree():
			return
		rendering_thread_working = true
		rendering_mutex.lock()
		rendering_callable = c
		rendering_parameters = p
		rendering_thread_running = true
		rendering_mutex.unlock()
		rendering_semaphore.post()
		while true:
			if rendering_mutex.try_lock():
				if not rendering_thread_running:
					break
				rendering_mutex.unlock()
			await get_tree().process_frame
		var rv = rendering_return_value
		rendering_mutex.unlock()
		clear_rendering_task()
		rendering_thread_working = false
		await get_tree().process_frame
		return rv
	else:
		var result = await c.callv(p)
		if rendering_device != null:
			device_resources.collect(rendering_device)
		return result

func clear_rendering_task() -> void:
	rendering_callable = Callable()
	rendering_parameters = []
	rendering_return_value = null

func create_rendering_device():
	rendering_device = RenderingServer.create_local_rendering_device()

func destroy_rendering_device():
	if rendering_device != null:
		device_resources.collect(rendering_device, true)
		rendering_device.free()
		rendering_device = null

func initialize_rendering_thread():
	if render_in_separate_thread:
		rendering_thread = Thread.new()
		rendering_mutex = Mutex.new()
		rendering_semaphore = Semaphore.new()
		var error := rendering_thread.start(self.thread_loop, Thread.PRIORITY_HIGH)
		if error != OK:
			rendering_thread = null
			printerr("Could not start rendering thread: ", error_string(error))
			return
		await thread_run(self.create_rendering_device)
	else:
		create_rendering_device()

func stop_rendering_thread():
	while rendering_thread_working:
		await get_tree().process_frame
	finish_rendering_thread()

func _exit_tree() -> void:
	# При остановке цикла в обход окна нового кадра уже не будет.
	finish_rendering_thread()

func finish_rendering_thread() -> void:
	if not render_in_separate_thread:
		destroy_rendering_device()
		return
	if rendering_thread == null:
		return
	# Поток держит мьютекс до конца операции. Пробуждение без задания
	# завершает цикл и освобождает устройство в создавшем его потоке.
	rendering_mutex.lock()
	rendering_thread_running = false
	rendering_mutex.unlock()
	rendering_semaphore.post()
	rendering_thread.wait_to_finish()
	rendering_thread = null
	rendering_thread_working = false
	clear_rendering_task()

func request_rendering_device(user) -> RenderingDevice:
	while ! renderers_enabled or rendering_device_user != null:
		await self.free_rendering_device
	rendering_device_user = user
	var scene_tree : SceneTree = get_tree()
	if scene_tree:
		await scene_tree.process_frame
	return rendering_device

func release_rendering_device(user) -> void:
	if rendering_device_user != user:
		print("Release rendering device with incorrect user. Please fix your code")
	rendering_device_user = null
	free_rendering_device.emit()
