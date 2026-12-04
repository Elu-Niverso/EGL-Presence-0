extends MeshInstance3D

@export var host := "10.40.41.19"
@export var port := 8080
@export var path := "/video"

var _thread: Thread
var _running := false
var _mutex := Mutex.new()
var _latest: Image = null
var _tex: ImageTexture

func _ready() -> void:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material_override = mat
	_running = true
	_thread = Thread.new()
	_thread.start(_reader)

func _process(_dt: float) -> void:
	_mutex.lock()
	var img := _latest
	_latest = null
	_mutex.unlock()
	if img == null:
		return
	if _tex == null or _tex.get_size() != Vector2(img.get_size()):
		_tex = ImageTexture.create_from_image(img)
		(material_override as StandardMaterial3D).albedo_texture = _tex
	else:
		_tex.update(img)

func _reader() -> void:
	var tcp := StreamPeerTCP.new()
	print("Connecting to ", host, ":", port)
	var err := tcp.connect_to_host(host, port)
	print("connect_to_host returned: ", err)
	if err != OK:
		return
	var waited := 0
	while tcp.get_status() == StreamPeerTCP.STATUS_CONNECTING and waited < 5000:
		tcp.poll()
		OS.delay_msec(10)
		waited += 10
	print("TCP status: ", tcp.get_status())
	if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
		push_error("Could not connect to IP Webcam")
		return

	var req := "GET %s HTTP/1.1\r\nHost: %s\r\nConnection: keep-alive\r\n\r\n" % [path, host]
	tcp.put_data(req.to_utf8_buffer())

	var buf := PackedByteArray()
	while _running:
		tcp.poll()
		if tcp.get_status() != StreamPeerTCP.STATUS_CONNECTED:
			break
		var n := tcp.get_available_bytes()
		if n <= 0:
			OS.delay_msec(2)
			continue
		var res := tcp.get_data(n)
		if res[0] != OK:
			break
		buf.append_array(res[1])

		# Extract every complete JPEG (FFD8 ... FFD9) in the buffer
		while true:
			var s := _find_marker(buf, 0xD8, 0)
			if s < 0:
				buf.clear()
				break
			var e := _find_marker(buf, 0xD9, s + 2)
			if e < 0:
				if s > 0:
					buf = buf.slice(s)
				break
			var jpg := buf.slice(s, e + 2)
			buf = buf.slice(e + 2)
			var img := Image.new()
			if img.load_jpg_from_buffer(jpg) == OK:
				_mutex.lock()
				_latest = img   # drops older frames to keep latency low
				_mutex.unlock()
	tcp.disconnect_from_host()

func _find_marker(b: PackedByteArray, second: int, from: int) -> int:
	var i := b.find(0xFF, from)
	while i >= 0 and i + 1 < b.size():
		if b[i + 1] == second:
			return i
		i = b.find(0xFF, i + 1)
	return -1

func _exit_tree() -> void:
	_running = false
	if _thread:
		_thread.wait_to_finish()
