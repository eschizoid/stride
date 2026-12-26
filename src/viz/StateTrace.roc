import core.Bus
import core.Series
import Db
import DbTrace
import Notch

StateTrace :: [].{
	# The trace view's state, one field of the window's model (Ui.Model's
	# `trace`): its type, the value a load starts from, and what a finished
	# reload keeps of it. UpdateTrace steps it each frame and Trace draws it.

	# a W' balance as the trace draws it: kJ at each sample of a power
	# trace, with its W'; empty with the engine's reason when it has none,
	# and with no reason when the trace is not power (DbTrace.load_wbal!)
	Wbal : { line : List(F32), w_prime_kj : F32, low_kj : F32, past : Bool, why : Str }

	State : {
		# the selected session's samples, its blocks and its length in seconds
		samples : List(F32),
		segs : List(Db.Seg),
		dur : F32,
		# the picker, newest first, and the selection's index in it
		ids : List({ id : I64, day : Str, name : Str, sport : Str, chan : Str, setting : Str }),
		sel : U64,
		# the identity of the trace fetch that may still land: bumped on every
		# switch, stamped onto the fetch it spawns, and a reply applies only if
		# it carries the current value. A picker index is not an identity - it
		# is reused across switches and reassigned by a picker re-read - so a
		# reply is matched to its request, never to a position.
		gen : U64,
		# raised when a re-read picker no longer holds the SHOWN session, so
		# the next frame fetches the selection it fell to instead of leaving
		# the vanished session's samples under a neighbour's name; the frame
		# that spawns the fetch lowers it
		refetch : Bool,
		# true exactly while a fetch for the CURRENT gen is outstanding: a
		# switch to a session not in the boot cache fetches its samples off the
		# main loop and blanks the plot until they land, and this is what lets
		# the blank read as "loading" rather than as the "no samples" message,
		# which is only true of a session whose stream really is empty. Raised
		# when that fetch spawns; lowered by its reply, or by a later switch
		# that answers from the cache and so has nothing outstanding.
		loading : Bool,
		# a ghost fetch spawned for the current generation has not answered yet
		ghost_loading : Bool,
		day : Str,
		# what the y axis is counting for the SELECTED session, which follows
		# the stream it actually carries rather than its sport alone: watts
		# where a power meter recorded them, pace on a pace family carrying
		# distance and time, heart rate otherwise. Strength work never has
		# watts, and neither does a road ride without a meter.
		unit : Str,
		# the SELECTED session's distance splits, present only for the pace
		# channel - the same core.Series rows the CLI prints, segmented at
		# the athlete's split length
		splits : List(Series.Split),
		# the selected swim's laps and pool when its laps mark a rest, shown
		# in the splits' place
		laps : Db.LapPanel,
		# the selected strength session's stored sets, empty for any other
		sets : Db.StrengthLog,
		# the selected session's heart rate beside its power or pace, drawn
		# on the trace's own time base; empty when heart rate is the trace
		# itself or the stream carries none
		hr : List(F32),
		# the selected session's W' balance
		wbal : Wbal,
		# the selected session's cadence, stroke rate or steps and each work
		# block's (DbTrace.load_cad!)
		cadence : DbTrace.Cad,
		# the trace's layers as the athlete left them, kept in config across
		# launches (core Bus.layers_key)
		layers : Bus.Layers,
		# the picker's sport filter; "" offers every sport. [ and ] step to
		# the next session this filter admits, so the selection index still
		# addresses the full menu and every cache lookup stays valid
		sport : Str,
		ghost : List(F32),
		ghost_dur : F32,
		ghost_sel : I64,
		# the ghost fetch's identity, as gen is the trace's: bumped on every
		# ghost change including a dismissal, so a slow load can neither
		# resurrect a cleared ghost nor overwrite a newer pick
		ghost_gen : U64,
		ghost_day : Str,
		# the trace camera: zoom >= 1 windows [pan, pan + 1/zoom] of the session
		zoom : F32,
		pan : F32,
		# the wheel's swipe on the trace (Notch.zoom)
		swipe : Notch.Swipe,
		# the sessions whose samples are in memory, by picker index: the load
		# caches the newest and a picker re-read empties it; a switch or ghost
		# to a cached index answers without a fetch
		cache : List({ tr : List(F32), hr : List(F32), sg : List(Db.Seg), du : F32, un : Str, sp : List(Series.Split), lp : Db.LapPanel, st : Db.StrengthLog, wb : Wbal, cd : DbTrace.Cad }),
	}

	# the trace with no session: an empty picker and plot, the default
	# layers, no ghost and the camera at home
	initial : State
	initial = {
		samples: [],
		segs: [],
		dur: 1.0,
		ids: [],
		sel: 0,
		gen: 0,
		refetch: Bool.False,
		loading: Bool.False,
		ghost_loading: Bool.False,
		day: "",
		unit: "W",
		splits: [],
		laps: Db.no_laps,
		sets: { rows: [], pasted: Bool.False },
		hr: [],
		wbal: DbTrace.no_wbal,
		cadence: DbTrace.no_cad,
		layers: Bus.default_layers,
		sport: "",
		ghost: [],
		ghost_dur: 1.0,
		ghost_sel: -1,
		ghost_gen: 0,
		ghost_day: "",
		zoom: 1.0,
		pan: 0.0,
		swipe: Notch.no_swipe,
		cache: [],
	}

	# What a finished reload leaves of the trace: the fresh load's, which
	# opens on the newest session, but for the layers the athlete has set
	# since the window opened; a model still booting takes the load's, which
	# are the ones kept in config.
	on_reload : State, State, Bool -> State
	on_reload = |kept, fresh, booting| { ..fresh, layers: if (booting) fresh.layers else kept.layers }
}

# a reload keeps the layers set on screen and takes everything else fresh;
# while booting the load's layers stand
expect {
	on = { blocks: Bool.True, hr: Bool.True, wbal: Bool.True }
	kept = { ..StateTrace.initial, layers: on, sel: 4, zoom: 3.0 }
	r = StateTrace.on_reload(kept, StateTrace.initial, Bool.False)
	r.layers == on and r.sel == 0 and r.zoom == 1.0 and (StateTrace.on_reload(kept, StateTrace.initial, Bool.True)).layers == Bus.default_layers
}
