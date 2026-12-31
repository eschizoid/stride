import rr.Text
import Db

StateBoard :: [].{
	# The form board's state, one field of the window's model (Ui.Model's
	# `board`): its type. A load reads it whole, and a finished reload
	# takes the fresh load's. UpdateBoard steps the day cursor the board
	# shares with the log, and Board draws it.

	# a copy the window prepared at load beside the string and size it was
	# prepared from, for text no view can derive again from the model
	Txt : { p : Text.Prepared, s : Str, size : F32 }

	State : {
		# the key's three words
		leg_fit : Text.Prepared,
		leg_fat : Text.Prepared,
		leg_form : Text.Prepared,
		# the next event's line, the tile beside it and its warning, each
		# with whether the load found one
		ev_label : Txt,
		ev_found : Bool,
		ev_idx : U64,
		ev_warn : Txt,
		ev_warn_found : Bool,
		ev_tile_name : List(Txt),
		ev_tile_proj : List(Txt),
		ev_tile_sub : Txt,
		# the compact event card's days and name (Board.ev_short_of)
		ev_short : { lead : Str, name : Str },
		# the form board's band and whether its tiles stand compact, laid out
		# once for a frame (Board.laid); a model the window keeps holds none
		laid : [Unlaid, Laid({ band : { notes : List({ note : [Warn, Key, Check, Fam, Unloaded, Filled, Seed], lines : List(Str) }), dropped : U64, rows : U64 }, compact : Bool })],
		# the note that the series is behind today, and whether it is
		stale : Text.Prepared,
		stale_found : Bool,
		kpis : List({ v : Text.Prepared, cap : Text.Prepared, sel : U8 }),
		# the engine's projected series past the plot's last day through the
		# written plan's last session (Board.plan_span), empty when nothing
		# is planned ahead, and the board's key for each range, naming the
		# days that range draws
		proj : List(Db.ProjDay),
		proj_keys : List({ r : U64, t : Txt }),
		# the forecast check's line under the key, none or one
		proj_check : List(Txt),
		zero_note : Text.Prepared,
		# the last ride's line, and whether it is recent enough to show
		ridden_found : Bool,
		ridden_note : Txt,
		# each family's fitness on the series' today and the last day it
		# carried load (Db.load_family_today!), which the board names for the
		# families its range holds
		fam_fit : List(Db.FamFit),
		hint : Text.Prepared,
		empty : Text.Prepared,
	}
}
