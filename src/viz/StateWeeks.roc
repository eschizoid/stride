import rr.Text
import Db

StateWeeks :: [].{
	# The weeks tab's state, shared by its zones and load modes, one field of
	# the window's model (Ui.Model's `weeks`): its type. A load reads it
	# whole, and a finished reload takes the fresh load's. UpdateLists and
	# UpdateBoard step the picked week, and Zones and Ramp draw it.

	State : {
		# each week's time in zones, the athlete's heart-rate zones, and what
		# the easy-hard split is measured by
		zones : List(Db.ZoneWeek),
		hr_zones : Db.HrZones,
		basis : Db.ZoneBasis,
		zones_title : Text.Prepared,
		zones_hint : Text.Prepared,
		# each week's load and its ramp
		ramp : List(Db.RampWeek),
		ramp_title : Text.Prepared,
		ramp_hint : Text.Prepared,
		# the week picked, shared by both modes; empty when none is picked
		cursor : Str,
	}
}
