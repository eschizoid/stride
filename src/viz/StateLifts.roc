import Db

StateLifts :: [].{
	# The lifts view's state, one field of the window's model (Ui.Model's
	# `lifts`): its type. A load reads it whole, and a finished reload takes
	# the fresh load's. UpdateLists steps its offsets and Strength draws it.

	State : {
		# the stored strength sets as the view reads them
		strength : Db.StrengthView,
		# the first row drawn in the lifts list and in the session card
		# (Scroll)
		off : U64,
		last_off : U64,
	}
}
