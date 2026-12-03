extends RefCounted
## Camera updater and publish, 90:9E98..A005. State is the VM's WRAM, not a scene timeline.
## The host calls update once at the camera phase of a frame-logic pass.

static func signed(v: int) -> int:
	return (v & 0xFFFF) - 0x10000 if v & 0x8000 else v & 0xFFFF

static func reset(vm, defaults: Dictionary) -> void:
	vm.wr16(0x0F3A, 0)
	for a in [0x2401, 0x2403, 0x2405, 0x2407]:
		vm.wr16(a, 0)
	vm.wr16(0x242B, int(defaults.target))
	vm.wr16(0x242D, int(defaults.target))
	vm.wr16(0x242F, int(defaults.speed))
	for i in range(4):
		vm.wr16(0x240F + 2 * i, int(defaults.deadzone[i]))

## Zone-entry set, 90:94D2. The entity position and level bounds belong to the scene loader.
static func place(vm, entity_x: int, entity_y: int) -> void:
	vm.wr16(0xBF, clampi(entity_x - 0x80, vm.rd16(0x23E9), vm.rd16(0x23ED) - 0x100))
	vm.wr16(0xC1, clampi(entity_y - 0x70, vm.rd16(0x23EB), vm.rd16(0x23EF) - 0xE0))
	vm.wr16(0x59, vm.rd16(0xBF))
	vm.wr16(0x5B, vm.rd16(0xC1))

static func _chase(vm, obj: int) -> void:
	if obj == 0:
		return
	for axis in range(2):
		var cell := 0xBF + 2 * axis
		var pos: int = vm.rd16(obj + 0x1A + 2 * axis)
		var lo: int = (pos - vm.rd16(0x240F + 4 * axis)) & 0xFFFF
		var cur: int = vm.rd16(cell)
		if signed(lo - cur) < 0:
			vm.wr16(cell, lo)
		else:
			var hi: int = (pos + vm.rd16(0x2411 + 4 * axis) - (0x100 if axis == 0 else 0xE0)) & 0xFFFF
			if signed(hi - cur) >= 0:
				vm.wr16(cell, hi)

static func seek(previous: int, target: int, speed: int) -> int:
	var delta := signed(target - previous)
	if delta > speed:
		return (previous + speed) & 0xFFFF
	if delta < -speed:
		return (previous - speed) & 0xFFFF
	return target & 0xFFFF

static func update(vm) -> void:
	var old_x: int = vm.rd16(0xBF)
	var old_y: int = vm.rd16(0xC1)
	if not (vm.rd16(0x242B) & 0x8000):
		vm.wr16(0xBF, vm.rd16(0x242B))
		vm.wr16(0xC1, vm.rd16(0x242D))
	else:
		_chase(vm, vm.rd16(0x0F44))
		_chase(vm, vm.rd16(0x143C))
		if vm.rd16(0x0F86) & 0x4000:
			var ceiling: int = (vm.rd16(0x0617) - 0x60) & 0xFFFF
			if signed(ceiling - vm.rd16(0xC1)) < 0:
				vm.wr16(0xC1, ceiling)
		vm.wr16(0xBF, clampi(signed(vm.rd16(0xBF)), vm.rd16(0x23E9), vm.rd16(0x23ED) - 0x100))
		vm.wr16(0xC1, clampi(signed(vm.rd16(0xC1)), vm.rd16(0x23EB), vm.rd16(0x23EF) - 0xE0))
	var speed: int = vm.rd16(0x242F) >> 4
	var fraction: int = (vm.rd16(0x242F) & 0xF) + vm.rd16(0x0F3A)
	if fraction & 0xFFF0:
		speed += 1
		fraction &= 0xF
	vm.wr16(0x0F3A, fraction)
	vm.wr16(0xBF, seek(old_x, vm.rd16(0xBF), speed))
	vm.wr16(0xC1, seek(old_y, vm.rd16(0xC1), speed))
	vm.wr16(0x59, clampi(signed(vm.rd16(0xBF) + vm.rd16(0xC5)), 0, vm.rd16(0x08F6)))
	vm.wr16(0x5B, clampi(signed(vm.rd16(0xC1) + vm.rd16(0xC7)), 0, vm.rd16(0x08F8)))
	vm.camera_publish(vm.rd16(0xBF), vm.rd16(0xC1))
