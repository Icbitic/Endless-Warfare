extends Node

const PROTOCOL = GameProtocol.VERSION
const MAX_PEERS = 256
const MAX_SUBSCRIPTIONS = 192
var config: Dictionary
var manifest: Dictionary
var atlas: DomainAtlas
var domain_planning: DomainPlanningService
var home_planning: HomePlanningService
var generation_budget: GenerationBudget
var terrain: TerrainService
var kernel: ClusterKernel
var listener = TCPServer.new()
var tls_options: TLSOptions
var trusted_chain: X509Certificate
var boot = Crypto.new().generate_random_bytes(16).hex_encode()
var serving = false


var requests: NativeRequests
var transport: ServerTransport
var gateway: GatewayRouter
var host_requests: HostRequests
var maintenance: ServerMaintenance

func _ready():
	requests = NativeRequests.new(self)
	transport = ServerTransport.new(self)
	gateway = GatewayRouter.new(self)
	host_requests = HostRequests.new(self)
	maintenance = ServerMaintenance.new(self)
	Engine.max_fps = 120
	var args = OS.get_cmdline_user_args()
	var index = args.find("--server-config")
	if index < 0 or index + 1 >= args.size():
		_fail("A server configuration file is required")
		return
	var raw: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[index + 1]))
	if not raw is Dictionary:
		_fail("Invalid server configuration")
		return
	config = raw
	if config.get("role") not in ["control", "host"] or not config.get("dsn") is String or not config.get("secret") is String or config.secret.length() < 32 or not DataChecks.integer(config.get("port"), 1024, 65535):
		_fail("Invalid role, database, port or cluster secret")
		return
	if config.has("tls_certificate"):
		var cert = X509Certificate.new()
		var key = CryptoKey.new()
		if cert.load(config.tls_certificate) != OK or key.load(config.get("tls_key", "")) != OK:
			_fail("Could not load server TLS identity")
			return
		tls_options = TLSOptions.server(key, cert)
	if config.has("tls_ca"):
		trusted_chain = X509Certificate.new()
		if trusted_chain.load(config.tls_ca) != OK:
			_fail("Could not load cluster TLS trust chain")
			return
	if config.get("bind", "127.0.0.1") not in ["127.0.0.1", "::1", "localhost"] and tls_options == null:
		_fail("Remote listeners require a TLS certificate and key")
		return
	if ClusterKernel.content_fingerprint() != ContentCatalog.built_in().fingerprint():
		print("WORLD_BUILD_MISMATCH")
		_fail("Native and Godot content differ; rebuild the native extension")
		return
	kernel = ClusterKernel.new()
	var error = kernel.start(JSON.stringify({"dsn": config.dsn, "host": config.get("id", "") if config.role == "host" else "", "boot": boot,
		"workers": config.get("workers", 2), "database_workers": config.get("database_workers", 1 if config.role == "control" else 2), "initialize": config.role == "control"}))
	if not error.ok:
		if error.get("code") == "build_mismatch":
			print("WORLD_BUILD_MISMATCH")
		_fail(error.get("error", "Could not start native runtime"))
		return
	if listener.listen(int(config.port), config.get("bind", "127.0.0.1")) != OK:
		_fail("Could not bind server listener")
		return
	if config.role == "control":
		manifest = {"protocol": PROTOCOL, "generator": TerrainGenerationProfile.VERSION, "seed": config.get("seed", 12345),
			"profile": TerrainGenerationProfile.new().snapshot(), "content": ContentCatalog.built_in().fingerprint(), "architecture": GameProtocol.ARCHITECTURE}
		requests.db({"op": "world", "manifest": manifest}, _world_started)
	else:
		requests.db({"op": "manifest"}, _world_started)

func _world_started(result: Dictionary):
	if not result.ok:
		if result.get("code") == "build_mismatch":
			print("WORLD_BUILD_MISMATCH")
		_fail(result.get("error", "World initialization failed"))
		return
	manifest = result.value
	var profile = TerrainGenerationProfile.from_dictionary(manifest.get("profile"))
	if profile == null or manifest.get("generator") != TerrainGenerationProfile.VERSION or manifest.get("protocol") != PROTOCOL or manifest.get("architecture") != GameProtocol.ARCHITECTURE or manifest.get("content") != ContentCatalog.built_in().fingerprint():
		_fail("Server build differs from the world manifest")
		return
	generation_budget = GenerationBudget.new(int(config.get("generation_workers", 1)), int(config.get("workers", 2)))
	if config.get("region_exchange") is String:
		WorldRegions.connect_local_cache(config.region_exchange, config.role == "control")
	if config.role == "host":
		terrain = TerrainService.new(int(manifest.seed), profile, generation_budget.capacity, generation_budget)
		requests.db({"op": "register", "host": config.id, "boot": boot, "endpoint": {"address": config.get("advertise", "127.0.0.1"), "port": config.port, "tls": tls_options != null, "tls_name": config.get("tls_name", config.get("advertise", "127.0.0.1"))}}, func(r):
			if not r.ok:
				_fail(r.get("error", "Host registration failed"))
			else:
				_became_ready())
	else:
		atlas = DomainAtlas.new(int(manifest.seed), profile)
		domain_planning = DomainPlanningService.new(atlas, generation_budget.capacity, generation_budget)
		home_planning = HomePlanningService.new(int(manifest.seed), profile, generation_budget.capacity, generation_budget)
		_became_ready()

func _became_ready():
	serving = true
	print("CLUSTER_READY ", config.role, " ", config.get("id", "gateway"), " ", config.port)

func _fail(message: String):
	push_error(message)
	get_tree().quit(1)

func _process(_delta: float):
	if not kernel:
		return
	for raw in kernel.poll():
		var result: Variant = JSON.parse_string(raw)
		if result is Dictionary:
			requests.complete(result.get("request_id", ""), result)
	if terrain:
		terrain.poll(false)
	if domain_planning:
		domain_planning.poll(false)
	if home_planning:
		home_planning.poll(false)
	# Publish all completions before admission, so newly ready terrain is seen
	# before another background partition consumes the shared generation slot.
	if terrain:
		terrain.dispatch()
	if home_planning:
		home_planning.dispatch()
	if domain_planning:
		domain_planning.dispatch()
	transport.poll()
	requests.expire()
	maintenance.poll()

func _exit_tree():
	serving = false
	listener.stop()
	if transport:
		transport.shutdown()
	if requests:
		requests.shutdown()
	if terrain:
		terrain.shutdown()
	if domain_planning:
		domain_planning.shutdown()
	if home_planning:
		home_planning.shutdown()
	if kernel:
		kernel.stop()
