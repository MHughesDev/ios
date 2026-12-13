// Reattach after every shell render. Keep navigation state local to this tab.
Orbit.mountClient(1, (api) => {
	const device = document.getElementById("device");
	const sessions = new Map();
	const split = matchMedia("(min-width: 54rem) and (min-height: 35rem)");
	function updateGrid() {
		device.querySelector(".apps").inert =
			Boolean(api.snapshot().active) && !split.matches;
	}
	split.addEventListener("change", updateGrid);
	let last;

	function button(text, run) {
		const node = document.createElement("button");
		node.type = "button";
		node.textContent = text;
		node.addEventListener("click", run);
		return node;
	}

	function gestures(nav, home, recents) {
		let start;
		nav.addEventListener("pointerdown", (event) => {
			start = event.pointerType === "touch" && event.isPrimary ? event : null;
		});
		nav.addEventListener("pointercancel", () => {
			start = null;
		});
		nav.addEventListener("pointerup", (event) => {
			if (start?.pointerId !== event.pointerId) return;
			const up = start.clientY - event.clientY;
			const left = start.clientX - event.clientX;
			start = null;
			if (up > 48 && up > Math.abs(left) * 1.5) home();
			else if (left > 48 && left > Math.abs(up) * 1.5) recents();
		});
	}

	function showRecents(session, trigger) {
		if (device.querySelector("dialog[open]")) return;
		const dialog = document.createElement("dialog");
		dialog.className = "orbit-recents";
		dialog.setAttribute("aria-label", "Recent tools");
		const title = document.createElement("h2");
		title.textContent = "Recent tools";
		dialog.append(title);
		if (!session.recent.length) {
			const empty = document.createElement("p");
			empty.textContent = "Open a tool to see it here.";
			dialog.append(empty);
		}
		for (const tool of session.recent) {
			dialog.append(
				button(tool, () => {
					dialog.close();
					api.open(tool);
				}),
			);
		}
		dialog.append(button("Close", () => dialog.close()));
		dialog.onclose = () => {
			dialog.remove();
		};
		device.append(dialog);
		trigger.focus({ preventScroll: true });
		dialog.showModal();
	}

	function render(state) {
		// The shell saves the note. Only keep its caret and viewport in memory.
		if (last?.area) {
			const { selectionStart, selectionEnd, selectionDirection } = last.area;
			last.session.caret = { selectionStart, selectionEnd, selectionDirection };
		}
		const id = state.workspaces[state.index].id ?? state.index;
		if (!sessions.has(id)) sessions.set(id, { recent: [] });
		const session = sessions.get(id);
		const grid = device.querySelector(".apps");
		updateGrid();
		const area = device.querySelector("textarea");
		if (state.active) {
			session.recent = [
				state.active,
				...session.recent.filter((tool) => tool !== state.active),
			];
			if (area && session.caret) {
				const caret = session.caret;
				area.setSelectionRange(
					caret.selectionStart,
					caret.selectionEnd,
					caret.selectionDirection,
				);
				area.scrollTop = session.scrollTop ?? 0;
			}
			// A detached textarea reports zero. Capture its scroll while mounted.
			if (area) {
				const rememberScroll = () => {
					if (area.isConnected) session.scrollTop = area.scrollTop;
				};
				area.addEventListener("scroll", rememberScroll);
				area.addEventListener("blur", rememberScroll);
			}
			// The original shell loses unsubmitted text on redraw. The newer
			// shared Tasks tool owns and restores its own persisted draft.
			const task = device.querySelector(".panel form:not(.tool-row) input");
			if (state.active === "Tasks" && task && !task.value) {
				task.value = session.pending ?? "";
				task.addEventListener("input", () => {
					session.pending = task.value;
				});
				task.form.addEventListener(
					"submit",
					() => {
						if (task.value.trim()) session.pending = "";
					},
					true,
				);
			}
		} else if (last?.session === session && last.active) {
			const launcher = Array.from(grid.querySelectorAll("button")).find(
				(node) => node.getAttribute("aria-label") === last.active,
			);
			launcher?.focus();
		}
		last = { session, area, active: state.active };

		const nav = document.createElement("nav");
		nav.className = "orbit-nav";
		nav.setAttribute("aria-label", "Workspace navigation");
		const home = () => {
			if (state.active) api.home();
			else grid.querySelector("button")?.focus();
		};
		const back = button("Back", home);
		back.disabled = !state.active;
		const recent = button("Recents", () => showRecents(session, recent));
		nav.append(back, button("Home", home), recent);
		gestures(nav, home, () => showRecents(session, recent));
		device.querySelector(".home").replaceWith(nav);
	}

	render(api.snapshot());
	api.subscribe(render);
});
