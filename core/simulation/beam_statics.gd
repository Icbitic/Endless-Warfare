class_name BeamStatics
extends RefCounted

# Linear Euler-Bernoulli elements, SI units, displacement positive downwards.
# Two DOFs per node (deflection, slope). A half-bandwidth of three makes both
# assembly and Cholesky linear in beam length. No regularising/fake supports.
# Formulation: TU Delft, Computational Modelling, Euler-Bernoulli beam elements.
const BAND = 4

static func solve(lengths: PackedFloat64Array, rigidity: PackedFloat64Array, distributed: PackedFloat64Array,
		bearings: PackedInt32Array, nodal: PackedFloat64Array = PackedFloat64Array(), clamped: bool = false) -> Dictionary:
	var elements = lengths.size()
	var nodes = elements+1
	var size = nodes*2
	if elements == 0 or rigidity.size() != elements or distributed.size() != elements: return {"stable":false}
	if not nodal.is_empty() and nodal.size() != nodes: return {"stable":false}
	var matrix = PackedFloat64Array()
	var force = PackedFloat64Array()
	matrix.resize(size*BAND)
	force.resize(size)
	for i in range(nodes):
		if not nodal.is_empty(): force[2*i] = nodal[i]
	for i in range(elements):
		var length = lengths[i]
		if length <= 0.0 or rigidity[i] <= 0.0: return {"stable":false}
		var local = _stiffness(length,rigidity[i])
		var load = _load(length,distributed[i])
		for row in range(4):
			force[2*i+row] += load[row]
			for col in range(row+1): matrix[(2*i+row)*BAND+row-col] += local[row*4+col]
	var original = matrix.duplicate()
	var rhs = force.duplicate()
	var fixed: Dictionary[int,bool] = {}
	for node in bearings:
		if node < 0 or node >= nodes: return {"stable":false}
		fixed[2*node] = true
		if clamped: fixed[2*node+1] = true
	var scale_value = 0.0
	for i in range(size): scale_value = maxf(scale_value,matrix[i*BAND])
	for index: int in fixed:
		for other in range(maxi(0,index-3),mini(size,index+4)):
			matrix[maxi(index,other)*BAND+absi(index-other)] = 0.0
		matrix[index*BAND] = 1.0
		rhs[index] = 0.0
	var lower = PackedFloat64Array()
	lower.resize(matrix.size())
	for row in range(size):
		for col in range(maxi(0,row-3),row+1):
			var value = matrix[row*BAND+row-col]
			for k in range(maxi(0,row-3),col): value -= lower[row*BAND+row-k]*lower[col*BAND+col-k]
			if row == col:
				if value <= (1e-12 if fixed.has(row) else scale_value*1e-12): return {"stable":false}
				lower[row*BAND] = sqrt(value)
			else: lower[row*BAND+row-col] = value/lower[col*BAND]
	var displacement = PackedFloat64Array()
	displacement.resize(size)
	for row in range(size):
		var value = rhs[row]
		for col in range(maxi(0,row-3),row): value -= lower[row*BAND+row-col]*displacement[col]
		displacement[row] = value/lower[row*BAND]
	for row in range(size-1,-1,-1):
		var value = displacement[row]
		for col in range(row+1,mini(size,row+4)): value -= lower[col*BAND+col-row]*displacement[col]
		displacement[row] = value/lower[row*BAND]
	var residual = _multiply(original,displacement)
	for i in range(size): residual[i] -= force[i]
	var reactions = PackedFloat64Array()
	var moments = PackedFloat64Array()
	var shear = PackedFloat64Array()
	var sag = PackedFloat64Array()
	reactions.resize(nodes)
	moments.resize(elements)
	shear.resize(elements)
	sag.resize(elements)
	var applied_force = 0.0
	var applied_moment = 0.0
	var support_force = 0.0
	var support_moment = 0.0
	var coordinate = 0.0
	for i in range(nodes):
		applied_force += force[2*i]
		applied_moment += force[2*i]*coordinate+force[2*i+1]
		if fixed.has(2*i):
			reactions[i] = -residual[2*i]
			support_force += reactions[i]
			support_moment += reactions[i]*coordinate
		if fixed.has(2*i+1): support_moment -= residual[2*i+1]
		if i < elements: coordinate += lengths[i]
	for i in range(elements):
		var length = lengths[i]
		var local = _stiffness(length,rigidity[i])
		var load = _load(length,distributed[i])
		var end_force = PackedFloat64Array()
		end_force.resize(4)
		for row in range(4):
			end_force[row] = -load[row]
			for col in range(4): end_force[row] += local[row*4+col]*displacement[2*i+col]
		var critical = clampf(-end_force[0]/distributed[i],0.0,length) if absf(distributed[i]) > 1e-12 else 0.0
		for x in [0.0,length,critical]:
			moments[i] = maxf(moments[i],absf(-end_force[1]+end_force[0]*x+distributed[i]*x*x*.5))
		shear[i] = maxf(absf(end_force[0]),absf(end_force[0]+distributed[i]*length))
		for sample in range(9):
			var t = sample/8.0
			var w = (1.0-3*t*t+2*t*t*t)*displacement[2*i]+length*(t-2*t*t+t*t*t)*displacement[2*i+1]
			w += (3*t*t-2*t*t*t)*displacement[2*i+2]+length*(-t*t+t*t*t)*displacement[2*i+3]
			# Exact UDL particular solution, zero deflection/slope at both nodes.
			w += distributed[i]*pow(length,4)*t*t*(1-t)*(1-t)/(24*rigidity[i])
			sag[i] = maxf(sag[i],absf(w))
	return {"stable":true,"displacement":displacement,"reactions":reactions,"moments":moments,
		"shear":shear,"sag":sag,"max_sag":Array(sag).max(),"load":applied_force,
		"force_error":absf(applied_force-support_force),"moment_error":absf(applied_moment-support_moment)}

static func _stiffness(length: float, rigidity: float) -> PackedFloat64Array:
	var a = 12*rigidity/pow(length,3)
	var b = 6*rigidity/(length*length)
	var c = 4*rigidity/length
	var d = 2*rigidity/length
	return PackedFloat64Array([a,b,-a,b,b,c,-b,d,-a,-b,a,-b,b,d,-b,c])

static func _load(length: float,weight: float) -> PackedFloat64Array:
	return PackedFloat64Array([weight*length*.5,weight*length*length/12,weight*length*.5,-weight*length*length/12])

static func _multiply(matrix: PackedFloat64Array,vector: PackedFloat64Array) -> PackedFloat64Array:
	var result = PackedFloat64Array()
	result.resize(vector.size())
	for row in range(vector.size()):
		for col in range(maxi(0,row-3),row+1):
			var value = matrix[row*BAND+row-col]
			result[row] += value*vector[col]
			if row != col: result[col] += value*vector[row]
	return result
