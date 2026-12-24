import Agent
import GateKit
import Pane
import Platform
import Term
import TermGrid
import TermView

GateCoach :: [].{
	# The coach panel's gate: its expects, below the block, on the faces,
	# sizes and judges of GateKit.
}

# ── the coach panel ─────────────────────────────────────────────────────
# The coach's panel writes its header, its chip, its hint and a stopped
# terminal's reason; in the default and the smallest window, with the
# keyboard on either side, and in every state, a live terminal with the
# Command keyboard and one with the other among them since their paste
# chords differ, and with the chip naming input lost or not, they pass the
# placement check and the wording rule, both measures.
expect {
	live = |child| Term.drawn({ ..TermGrid.empty, cols: 125, rows: 29, child }, Bool.False)
	states = List.concat(
		[
			Idle,
			Starting,
			live(Running),
			Term.drawn({ ..TermGrid.empty, cols: 125, rows: 29 }, Bool.True),
			live(Exited(127)),
			live(Signaled(9)),
			Term.started(Err("stride-term: 127.0.0.1:47821 is already in use by another program, so the coach panel cannot start. Quit the program holding that port and open the panel again.")),
			Term.landed(live(Running), Lost("stride-term no longer answers on 127.0.0.1:47821")),
			Term.started(Err(Term.release_text(47821, 1, "pkill -f stride-term") ?? "")),
			Term.started(Err(Agent.unread_text("database is locked"))),
			Term.started(Err(Agent.unknown_text("gemini"))),
			Term.started(Err(Term.replace_text)),
		],
		List.join_map(Platform.systems, |s| List.map(Agent.agents, |k| Term.started(Err(Agent.missing_text(k, s))))),
	)
	# what the chip says when input was lost, and when it was not
	lost = ["", "a paste was cut short: stride-term did not take the input", "typing was lost: stride-term did not take the input", "nothing pasted: the clipboard holds no text"]
	List.len(GateKit.panel_windows) == 6
		and List.all(
			GateKit.panel_windows,
			|pw|
				List.all(
					[Bool.True, Bool.False],
					|focused|
						List.all(
							states,
							|st|
								List.all(
									lost,
									|why| {
										m0 = GateKit.empty_model(pw.views)
										m = { ..m0, pane: { ..Pane.closed, open: Bool.True, focus: (if (focused) Coach else Views) }, coach: { ..m0.coach, link: st, who: "claude code", typing: { ..m0.coach.typing, err: why } } }
										GateKit.check_words(TermView.owned(m, pw.coach, focused, GateKit.measure)) == [] and GateKit.check_words(TermView.owned(m, pw.coach, focused, GateKit.builtin_measure)) == []
									},
								),
						),
				),
		)
}

# The line that says which agent runs, for each agent, in every panel
# window, with the keyboard on either side, passes the placement check and
# the wording rule in both measures, is written whole in the panel's
# smallest window, and takes its room from the grid rather than from the
# hint.
expect {
	live = Term.drawn({ ..TermGrid.empty, cols: 125, rows: 29, child: Running }, Bool.False)
	lines = List.map(Agent.agents, |k| Agent.told_text(Run(k)))
	List.all(
		GateKit.panel_windows,
		|pw|
			List.all(
				lines,
				|line|
					List.all(
						[Bool.True, Bool.False],
						|focused| {
							m0 = GateKit.empty_model(pw.views)
							m = { ..m0, pane: { ..Pane.closed, open: Bool.True, focus: (if (focused) Coach else Views) }, coach: { ..m0.coach, link: live, who: "claude code", telling: line } }
							owned = TermView.owned(m, pw.coach, focused, GateKit.measure)
							GateKit.check_words(owned) == [] and GateKit.check_words(TermView.owned(m, pw.coach, focused, GateKit.builtin_measure)) == []
								and List.any(owned, |o| o.key == "'${line}'")
								and (TermView.area(pw.coach, line)).h < (TermView.area(pw.coach, "")).h
						},
					),
			),
	)
}
