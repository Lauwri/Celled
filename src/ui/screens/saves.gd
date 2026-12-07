extends Screen
## Save management: continue, export, delete, import, and whole-profile backup.

const TMP_CHECK: String = "tmp/import_check.json"
const BACKUP_FORMAT: String = "origin-backup"

var _content: VBoxContainer


func _init() -> void:
	heading = "Saves"


func build() -> void:
	_content = UI.body_scroll(body)
	_fill()


func _fill() -> void:
	for c in _content.get_children():
		_content.remove_child(c)
		c.queue_free()
	_storage_warning()
	_content.add_child(UI.section("Saved worlds"))
	var slots: Array = Profile.save_slots()
	if slots.is_empty():
		_content.add_child(UI.note("No saved worlds. Start a solo run and it is saved automatically."))
	for s in slots:
		_content.add_child(_slot_card(s))
	_content.add_child(UI.button("Import a save file", _pick_save, "secondary", "upload"))
	_content.add_child(UI.section("Backup"))
	_content.add_child(UI.note("Export or restore this profile (progress, genome library, cosmetics) and its saved worlds as one file."))
	_content.add_child(UI.button("Export all data", export_all, "secondary", "download"))
	_content.add_child(UI.button("Import all data", _pick_backup, "secondary", "upload"))


func _storage_warning() -> void:
	if not Platform.is_web():
		return
	var msg: String = ""
	if not Platform.storage_available():
		msg = "This browser is not keeping saved data. Export a backup before closing the tab."
	elif not Platform.storage_persistent():
		msg = "The browser may clear saved data when space runs low. Allow persistent storage, and export backups regularly."
	if msg == "":
		return
	var card: Array = UI.card(true, 14, 8)
	_content.add_child(card[0])
	var h: HBoxContainer = UI.hbox(10)
	h.add_child(UI.icon("warning", 36.0, UI.ACCENT2))
	h.add_child(UI.note(msg, UI.ACCENT2))
	card[1].add_child(h)
	if Platform.storage_available():
		card[1].add_child(UI.button("Request persistent storage", func() -> void:
			Platform.request_persistent_storage(func(granted: bool) -> void:
				app.toast("Storage will be kept" if granted else "The browser declined", "good" if granted else "bad")
				_fill())))


func summary_text(s: Dictionary) -> String:
	var sm: Dictionary = s.get("summary", {})
	if sm.is_empty():
		return "No details available"
	var parts: Array = []
	parts.append("%d cells, stage %d" % [int(sm.get("cells", 0)), int(sm.get("stage", 1))])
	parts.append("time %s" % UI.mmss(float(sm.get("time", 0))))
	parts.append(String(sm.get("difficulty", "normal")).capitalize())
	parts.append("permadeath" if bool(sm.get("permadeath", false)) else "respawn")
	return ", ".join(parts)


func _slot_card(s: Dictionary) -> Control:
	var file: String = String(s["file"])
	var slot: String = file.trim_suffix(".json")
	var good: bool = bool(s["ok"])
	var sm: Dictionary = s.get("summary", {})
	var card: Array = UI.card(false, 14, 8)
	var v: VBoxContainer = card[1]
	v.add_child(UI.label(String(sm.get("species", slot)) if good else slot, 26, UI.TEXT if good else UI.DANGER, true))
	if not good:
		v.add_child(UI.note("This save is damaged and cannot be loaded. You can still export or delete it.", UI.DANGER))
	else:
		v.add_child(UI.note(summary_text(s)))
	v.add_child(UI.note("Slot %s, saved %s" % [slot, UI.date_text(s.get("saved_at", 0))]))
	var row := AutoGrid.new(170.0, 3, 8)
	v.add_child(row)
	var cont: Button = UI.button("Continue", func() -> void: app.resume_solo(slot), "primary", "play")
	cont.disabled = not good
	row.add_child(cont)
	row.add_child(UI.button("Export", func() -> void: export_slot(slot), "secondary", "download"))
	row.add_child(UI.button("Delete", func() -> void:
		app.confirm("Delete the save in slot \"%s\"? This cannot be undone." % slot, func() -> void: delete_slot(slot), "Delete", "Cancel", true), "danger", "trash"))
	return card[0]


func export_slot(slot: String) -> void:
	var bytes: PackedByteArray = Store.read_bytes(app.save_path(slot))
	if bytes.is_empty():
		app.toast("Could not read that save", "bad")
		return
	var where: String = Platform.download("origin-save-%s.json" % slot, bytes, "application/json")
	app.toast(where if where != "" else "Export failed", "good" if where != "" else "bad")


func delete_slot(slot: String) -> void:
	Store.delete(app.save_path(slot))
	app.toast("Save deleted", "good")
	_fill()


func _pick_save() -> void:
	Platform.pick_file(self, ".json,application/json", func(fname: String, bytes: PackedByteArray) -> void:
		if fname == "":
			return
		var err: String = import_save_bytes(bytes, fname)
		if err != "":
			app.toast(err, "bad")
		else:
			app.toast("Save imported", "good")
			_fill())


## Validates `bytes` as a solo save and stores it in a fresh slot. Returns "" or a readable error.
func import_save_bytes(bytes: PackedByteArray, fname: String = "") -> String:
	if bytes.is_empty():
		return "That file is empty or too large"
	if not Store.write_bytes(TMP_CHECK, bytes):
		return "Could not read the file"
	var r: Dictionary = Store.load_json(TMP_CHECK, Sim.SAVE_VERSION, LocalSession.migrate_save)
	Store.delete(TMP_CHECK)
	if not bool(r["ok"]):
		return "Not a valid save file: %s" % String(r.get("error", "unknown problem"))
	var s: LocalSession = LocalSession.from_save(r["data"])
	if s == null:
		return "That file is not a solo save from this game"
	var base: String = Profile.sanitize_name(fname.get_basename().trim_prefix("origin-save-"))
	if base == "":
		base = "import"
	var slot: String = base
	var n: int = 1
	while Store.exists(app.save_path(slot)):
		n += 1
		slot = "%s%d" % [base.substr(0, 12), n]
	if not Store.write_bytes(app.save_path(slot), bytes):
		return "Could not store the save"
	return ""


## Bundles the active profile and all saves into one JSON file.
func build_backup() -> PackedByteArray:
	Profile.save()
	var saves: Dictionary = {}
	for f in Store.list(Profile.saves_dir()):
		if String(f).ends_with(".json"):
			saves[f] = Store.read_bytes(Profile.saves_dir() + "/" + String(f)).get_string_from_utf8()
	var doc: Dictionary = {
		"format": BACKUP_FORMAT, "version": 1, "profile_name": Profile.current,
		"profile": Store.read_bytes(Profile._path(Profile.current)).get_string_from_utf8(),
		"settings": Settings.values.duplicate(true), "saves": saves,
	}
	return JSON.stringify(doc).to_utf8_buffer()


func export_all() -> void:
	var where: String = Platform.download("origin-backup-%s.json" % Daily.today(), build_backup(), "application/json")
	app.toast(where if where != "" else "Export failed", "good" if where != "" else "bad")


func _pick_backup() -> void:
	Platform.pick_file(self, ".json,application/json", func(fname: String, bytes: PackedByteArray) -> void:
		if fname == "":
			return
		var err: String = check_backup(bytes)
		if err != "":
			app.toast(err, "bad")
			return
		app.confirm("Restore this backup? It replaces the progress, genome library and saves of the profile \"%s\"." % Profile.current, func() -> void:
			var e2: String = restore_backup(bytes)
			app.toast("Backup restored" if e2 == "" else e2, "good" if e2 == "" else "bad")
			_fill(), "Restore", "Cancel", true))


## Returns "" when `bytes` is a usable backup, else a readable reason.
func check_backup(bytes: PackedByteArray) -> String:
	var doc: Variant = JSON.parse_string(bytes.get_string_from_utf8())
	if not (doc is Dictionary) or String(doc.get("format", "")) != BACKUP_FORMAT:
		return "Not an ORIGIN backup file"
	if not (doc.get("profile") is String) or not (doc.get("saves") is Dictionary):
		return "The backup is incomplete"
	if not Store.write_bytes(TMP_CHECK, String(doc["profile"]).to_utf8_buffer()):
		return "Could not read the backup"
	var r: Dictionary = Store.load_json(TMP_CHECK, Profile.VERSION, Profile._migrate)
	Store.delete(TMP_CHECK)
	if not bool(r["ok"]):
		return "The profile in the backup is damaged: %s" % String(r.get("error", ""))
	return ""


func restore_backup(bytes: PackedByteArray) -> String:
	var err: String = check_backup(bytes)
	if err != "":
		return err
	var doc: Dictionary = JSON.parse_string(bytes.get_string_from_utf8())
	if not Store.write_bytes(Profile._path(Profile.current), String(doc["profile"]).to_utf8_buffer()):
		return "Could not write the profile"
	for f in doc["saves"].keys():
		var fn: String = String(f).get_file()
		if fn.ends_with(".json"):
			var tb: PackedByteArray = String(doc["saves"][f]).to_utf8_buffer()
			Store.write_bytes(Profile.saves_dir() + "/" + fn, tb)
	Profile.load(Profile.current)
	return ""
