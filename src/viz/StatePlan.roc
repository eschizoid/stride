import rr.Text
import Db

StatePlan :: [].{
	# The plan tab's state, shared by its plan, log and year modes, one
	# field of the window's model (Ui.Model's `plan`): its type and what a
	# finished reload keeps of it. UpdateBoard and UpdateLists step it, and
	# Plan, Table and Heat draw it.

	State : {
		# the written plan's rows, the week's load and its sessions done of
		# those planned, and the stored forecast beside them (Db.load_forecast!)
		rows : List(Db.PlanRow),
		week_tss : Db.WeekLoad,
		week : { done : I64, total : I64 },
		wx : Db.Forecast,
		title : Text.Prepared,
		hint : Text.Prepared,
		# the plan ladder's offset in pixels (Scroll.px_step): its rows wrap to
		# different heights, so it moves by pixels where the lifts list moves by
		# rows
		week_off : F32,
		# the modifier that turns a UTC time into the athlete's (DbKit.today_mod!),
		# read at load, so the bus poll names a directive's day without a
		# zone lookup of its own
		day_mod : Str,
		# the year mode's event days and words
		heat_events : List(Str),
		heat_title : Text.Prepared,
		heat_hint : Text.Prepared,
		# the log mode's words, and the day its card has open with that day's
		# lines, which land after the day is picked
		table_hint : Text.Prepared,
		table_title : Text.Prepared,
		table_head : List(Text.Prepared),
		detail_day : Str,
		detail : List(Db.DayLine),
	}

	# What a finished reload leaves of the tab: the fresh load's, with the
	# log's open day and its lines kept.
	on_reload : State, State -> State
	on_reload = |kept, fresh| { ..fresh, detail_day: kept.detail_day, detail: kept.detail }
}
