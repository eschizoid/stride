import rr.Color
import Theme

NavIcons :: [].{

	# Every icon the window draws is Lucide's, rendered to a white PNG under
	# img/icons/ (img/make-icons.sh --lucide) and tinted by its caller as it
	# draws (Marks.icon!). This module names the file each tab's icon is, by
	# the view its pill opens, and the ink a pill hands its icon: the white
	# of the lit pill, the muted ink of the rest, so a tab wears no data
	# colour. A view with no file here gets no icon, and its pill is still
	# drawn.
	nav_file : U8 -> Str
	nav_file = |v|
		if (v == 0) "icons/chart-spline.png"
		else if (v == 1) "icons/zap.png"
		else if (v == 2) "icons/activity.png"
		else if (v == 4) "icons/calendar.png"
		else if (v == 6) "icons/chart-column.png"
		else if (v == 8) "icons/mountain.png"
		else if (v == 9) "icons/dumbbell.png"
		else if (v == 10) "icons/map-pin.png"
		else if (v == 14) "icons/heart.png"
		else if (v == 15) "icons/sliders-horizontal.png"
		else ""

	# the other icons: the coach chip's whistle, the career view's streak
	# flame, the settings view's read-only lock and its Strava check, the
	# globe on the map row's button to the world map and the list of places,
	# and the lifts stage's pause and play
	whistle_file : Str
	whistle_file = "icons/whistle.png"

	flame_file : Str
	flame_file = "icons/flame.png"

	lock_file : Str
	lock_file = "icons/lock.png"

	check_file : Str
	check_file = "icons/check.png"

	globe_file : Str
	globe_file = "icons/globe.png"

	# the lifts stage's pause chip: Lucide's pause while the movement plays,
	# its play while it does not
	pause_file : Str
	pause_file = "icons/pause.png"

	play_file : Str
	play_file = "icons/play.png"

	# every icon file the window loads at boot beside the weather's
	files : List(Str)
	files = List.concat(List.keep_if(List.map(tab_views, nav_file), |f| f != ""), [whistle_file, flame_file, lock_file, check_file, globe_file, pause_file, play_file])

	# the views a tab opens, each with an icon (Chrome holds its nav to them)
	tab_views : List(U8)
	tab_views = [0, 1, 2, 4, 6, 8, 9, 10, 14, 15]

	# the ink a pill hands its icon: white on the lit pill, muted on the rest
	nav_ink : Bool -> Color.Rgba
	nav_ink = |on| if (on) Theme.ink else Theme.ink_muted
}

# every tab has an icon, each its own file under img/icons/
expect {
	fs = List.map(NavIcons.tab_views, NavIcons.nav_file)
	List.all(fs, |f| Str.starts_with(f, "icons/") and Str.ends_with(f, ".png")) and List.all(fs, |f| List.count_if(fs, |g| g == f) == 1)
}

# the files loaded are the tabs' icons and the seven others, each once
expect List.len(NavIcons.files) == List.len(NavIcons.tab_views) + 7 and List.all(NavIcons.files, |f| List.count_if(NavIcons.files, |g| g == f) == 1)
