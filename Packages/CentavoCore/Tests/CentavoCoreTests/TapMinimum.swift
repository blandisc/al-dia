/// Allow only 0.01 pt for rounding in layout and accessibility frames.
func meetsTapMinimum(_ points: Double) -> Bool {
    points >= 44 - 0.01
}
