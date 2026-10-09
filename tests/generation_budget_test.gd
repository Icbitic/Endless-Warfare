extends SceneTree

func _initialize():
	var budget = GenerationBudget.new(2)
	assert(budget.acquire("terrain"))
	assert(budget.acquire("domains"))
	assert(not budget.acquire("homes"))
	assert(not budget.acquire("terrain"))
	budget.release(Time.get_ticks_usec())
	assert(not budget.acquire("terrain"))
	assert(budget.acquire("homes"))
	budget.release(Time.get_ticks_usec())
	assert(budget.acquire("terrain"))
	budget.release(Time.get_ticks_usec())
	budget.release(Time.get_ticks_usec())
	assert(budget.stats().active == 0 and budget.stats().peak == 2)
	print("GENERATION_BUDGET_RESULT: PASS")
	quit()
