shader_type canvas_item;

// Exercises the per-instance attribute paths the defect zeroes out:
// COLOR carries the instance color, INSTANCE_CUSTOM the custom data
// (used here as a small per-instance jitter offset).
void vertex() {
	VERTEX += INSTANCE_CUSTOM.xy;
}
