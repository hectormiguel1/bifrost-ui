// Themed widgets composed from Bifröst elements. The application owns its model.
// Widgets keep their own drag, popup and scroll state under the ids they are given.
package ui

import bf "bifrost:."
import "base:intrinsics"
import "core:fmt"

// As a border_width in a style, no border over whatever the theme has. style_merge clamps it to zero.
NONE :: f32(-1)

// As a radius in a style, square corners over whatever the theme has.
SQUARE :: NONE

// A color that counts as set but cannot be seen. It stands in where a zero color would take a default.
CLEAR :: bf.Color{0, 0, 0, 0.001}

Tone :: enum {Neutral, Accent, Success, Warning, Danger, Info}

Variant :: enum {Flat, Filled, Tonal, Outlined, Danger, Ghost}

Density :: enum {Default, Compact, Comfortable}

// Preview follows a drag, Commit ends it, Cancel restores the value from before it.
Phase :: enum u8 {Preview, Commit, Cancel}

Color_Scheme :: struct {
	canvas, surface, raised, inset: bf.Color, // page, panels, controls, wells
	hover, pressed, selected:       bf.Color, // rows and flat controls
	outline, divider:               bf.Color,
	text, muted:                    bf.Color,
	accent, on_accent, accent_soft: bf.Color,
	success, warning, danger, info: bf.Color,
	scrim, glass:                   bf.Color, // behind dialogs, and panels over an image
}

Radii :: struct {small, medium, large: f32}

Spacing :: struct {xs, sm, md, lg, xl: f32}

Typography :: struct {caption, body, title, heading: f32}

// A plain value. Build one from dark_theme or light_theme, change any field, and pass it to every widget.
Theme :: struct {
	colors:  Color_Scheme,
	radii:   Radii,
	space:   Spacing,
	font:    Typography,
	density: Density,
	blur:    f32, // backdrop blur of glass, in logical px
}

dark_theme :: proc() -> Theme {
	return {
		colors = {
			canvas = bf.rgb(0x0E1116), surface = bf.rgb(0x161B22), raised = bf.rgb(0x21262D), inset = bf.rgb(0x0A0D12),
			hover = bf.rgb(0x2A313A), pressed = bf.rgb(0x1B2028), selected = bf.rgb(0x1F3350),
			outline = bf.rgb(0x3D4654), divider = bf.rgb(0x262C36),
			text = bf.rgb(0xE6EAF0), muted = bf.rgb(0x9AA4B2),
			accent = bf.rgb(0x5B9DFF), on_accent = bf.rgb(0x0B1220), accent_soft = bf.rgb(0x1C2F4D),
			success = bf.rgb(0x4CC38A), warning = bf.rgb(0xF2B551), danger = bf.rgb(0xF2667A), info = bf.rgb(0x56C2E6),
			scrim = bf.rgba(0x00000099), glass = bf.rgba(0x161B22D1),
		},
		radii = {3, 6, 10}, space = {2, 4, 8, 12, 16}, font = {12, 14, 16, 20}, blur = 6,
	}
}

light_theme :: proc() -> Theme {
	th := dark_theme()
	th.colors = {
		canvas = bf.rgb(0xF4F6F9), surface = bf.rgb(0xFFFFFF), raised = bf.rgb(0xEEF1F5), inset = bf.rgb(0xE4E8EE),
		hover = bf.rgb(0xE2E7EE), pressed = bf.rgb(0xD5DBE4), selected = bf.rgb(0xD6E6FF),
		outline = bf.rgb(0xB4BDCA), divider = bf.rgb(0xDDE2E9),
		text = bf.rgb(0x1A1F27), muted = bf.rgb(0x5C6675),
		accent = bf.rgb(0x1F6FEB), on_accent = bf.rgb(0xFFFFFF), accent_soft = bf.rgb(0xDCE9FF),
		success = bf.rgb(0x1F8F5F), warning = bf.rgb(0xA86A00), danger = bf.rgb(0xC9304A), info = bf.rgb(0x0F7FA8),
		scrim = bf.rgba(0x10141A66), glass = bf.rgba(0xFFFFFFD1),
	}
	return th
}

// The same theme with shorter controls and three quarters of the spacing.
compact :: proc(th: Theme) -> Theme {
	t := th
	t.density = .Compact
	for &v in ([^]f32)(&t.space)[:size_of(Spacing) / size_of(f32)] do v *= 0.75
	return t
}

// A density outside the enum reads as Default, so a bad value cannot index past the height tables.
@(private) density_of :: proc(th: Theme) -> Density {
	return th.density if int(th.density) >= 0 && int(th.density) < len(Density) else .Default
}

control_height :: proc(th: Theme) -> f32 {
	heights := [Density]f32{.Default = 32, .Compact = 26, .Comfortable = 40}
	return heights[density_of(th)]
}

row_height :: proc(th: Theme) -> f32 {
	heights := [Density]f32{.Default = 28, .Compact = 24, .Comfortable = 36}
	return heights[density_of(th)]
}

tone_color :: proc(th: Theme, tone: Tone) -> bf.Color {
	if int(tone) < 0 || int(tone) >= len(Tone) do return {}
	c := th.colors
	colors := [Tone]bf.Color{
		.Neutral = c.muted, .Accent = c.accent, .Success = c.success,
		.Warning = c.warning, .Danger = c.danger, .Info = c.info,
	}
	return colors[tone]
}

// Every nonzero field of over replaces the one in base. Zero means unset, so an override cannot
// clear a flag or pick an enum's first value. SQUARE is negative, so it clears a radius or border.
style_merge :: proc(base, over: bf.Style) -> bf.Style {
	out := base
	style_apply(&out, over)
	return out
}

// style_merge in place: an empty over is skipped, and the clamps hold either way.
@(private) style_apply :: #force_inline proc(dst: ^bf.Style, over: bf.Style) {
	if over != {} do merge_style(dst, over)
	dst.radius, dst.border_width = max(dst.radius, 0), max(dst.border_width, 0)
}

// A field added to bf.Style or layout.Style fails here until merge_style takes it.
#assert(intrinsics.type_struct_field_count(bf.Style) == 24)
#assert(intrinsics.type_struct_field_count(type_of(bf.Style{}.box)) == 13)

@(private) take :: proc(dst: ^$T, src: T) {
	if src != {} do dst^ = src
}

@(private) merge_style :: proc(out: ^bf.Style, over: bf.Style) {
	take(&out.direction, over.direction)
	take(&out.width, over.width)
	take(&out.height, over.height)
	take(&out.min_width, over.min_width)
	take(&out.min_height, over.min_height)
	take(&out.max_width, over.max_width)
	take(&out.max_height, over.max_height)
	take(&out.grow, over.grow)
	take(&out.shrink, over.shrink)
	take(&out.gap, over.gap)
	take(&out.padding, over.padding)
	take(&out.align, over.align)
	take(&out.justify, over.justify)
	take(&out.id, over.id)
	take(&out.bg, over.bg)
	take(&out.fg, over.fg)
	take(&out.hover, over.hover)
	take(&out.pressed, over.pressed)
	take(&out.border, over.border)
	take(&out.focus, over.focus)
	take(&out.border_width, over.border_width)
	take(&out.radius, over.radius)
	take(&out.font_size, over.font_size)
	take(&out.backdrop_blur, over.backdrop_blur)
	take(&out.text_align, over.text_align)
	take(&out.clip, over.clip)
	take(&out.disabled, over.disabled)
	take(&out.bold, over.bold)
	take(&out.mono, over.mono)
	take(&out.focusable, over.focusable)
	take(&out.aux_buttons, over.aux_buttons)
	take(&out.scroll, over.scroll)
	take(&out.paint, over.paint)
	take(&out.on_click, over.on_click)
	take(&out.on_event, over.on_event)
	take(&out.user, over.user)
}

@(private) mix :: proc(a, b: bf.Color, t: f32) -> bf.Color {
	return a + (b - a) * t
}

@(private) fade :: proc(c: bf.Color, alpha: f32) -> bf.Color {
	return {c.r, c.g, c.b, c.a * alpha}
}

// A disabled control, made inert. It keeps its id, so a press on it stops there and bubbles to the
// overlay around it, but it is dimmed and takes no focus, click, key or hover.
@(private) inert_disabled :: proc(s: ^bf.Style) {
	s.bg.a *= 0.5
	s.fg.a *= 0.5
	s.border.a *= 0.5
	s.focusable, s.aux_buttons, s.disabled = false, false, false
	s.on_click, s.on_event = nil, nil
	s.hover, s.pressed = {}, {}
}

// False for NaN and both infinities.
@(private) finite :: proc(x: f64) -> bool {
	return x - x == 0
}

// Text formatted into frame memory.
@(private) fstr :: proc(ui: ^bf.UI, format: string, args: ..any) -> string {
	buf: [160]u8
	return bf.frame_string(ui, fmt.bprintf(buf[:], format, ..args))
}

// Names for bf.sub. One enum for the package, so two parts of a widget never share an id.
@(private) Part :: enum {
	Body, Toggle, Scrim, Panel, Field, Clear, Less, More, Row, Head, Trap, Menu, Browse, Plane, Hue, Alpha,
	Item, Divider, Ruler, Clip, Close, Second, Scroll, Action,
}

// A passive wrapper must stay transparent to hit testing. Give it a target
// only when the caller adds interaction to the wrapper itself.
@(private) widget_box :: proc(parent: bf.Element, id: u64, style: bf.Style) -> bf.Element {
	s := style
	if s.id == 0 && (s.on_event != nil || s.on_click != nil || s.focusable || s.aux_buttons || s.scroll != nil) {
		s.id = id
	}
	return bf.div(parent, s)
}

// The widget's callbacks and the caller's, each with its own user.
@(private) Callbacks :: struct {
	user:     rawptr,
	on_event: proc(user: rawptr, id: u64, event: bf.Event) -> bool,
	on_click: proc(user: rawptr, id: u64),
	paint:    proc(c: bf.Canvas, user: rawptr),
}

@(private) Hooks :: struct {
	own, caller: Callbacks,
}

// Every widget that needs Style.user installs its callbacks here, so a callback from the caller's
// style never sees the widget's pointer. The widget's runs first; an event it takes stops there.
@(private) hook :: proc(
	ui: ^bf.UI, s: ^bf.Style, user: rawptr,
	on_event: proc(user: rawptr, id: u64, event: bf.Event) -> bool = nil,
	on_click: proc(user: rawptr, id: u64) = nil,
	paint: proc(c: bf.Canvas, user: rawptr) = nil,
) {
	// Nothing to chain: the widget's callbacks go straight on the style, with no frame memory.
	if s.on_event == nil && s.on_click == nil && s.paint == nil {
		s.user, s.on_event, s.on_click, s.paint = user, on_event, on_click, paint
		return
	}
	h := bf.frame_new(ui, Hooks)
	h.caller = {s.user, s.on_event, s.on_click, s.paint}
	h.own = {user, on_event, on_click, paint}
	s.user = h
	if on_event != nil || s.on_event != nil do s.on_event = hook_event
	if on_click != nil || s.on_click != nil do s.on_click = hook_click
	if paint != nil || s.paint != nil do s.paint = hook_paint
}

@(private) hook_event :: proc(user: rawptr, id: u64, ev: bf.Event) -> bool {
	h := cast(^Hooks)user
	if h.own.on_event != nil && h.own.on_event(h.own.user, id, ev) do return true
	return h.caller.on_event != nil && h.caller.on_event(h.caller.user, id, ev)
}

@(private) hook_click :: proc(user: rawptr, id: u64) {
	h := cast(^Hooks)user
	if h.own.on_click != nil do h.own.on_click(h.own.user, id)
	if h.caller.on_click != nil do h.caller.on_click(h.caller.user, id)
}

@(private) hook_paint :: proc(c: bf.Canvas, user: rawptr) {
	h := cast(^Hooks)user
	if h.own.paint != nil do h.own.paint(c, h.own.user)
	if h.caller.paint != nil do h.caller.paint(c, h.caller.user)
}

// Click behavior shared by toggles and choices: flip a flag or store an index, then call the caller's hook.
// The hook is the on_click and user of the style the caller passed.
@(private) Bind :: struct {
	flag:  ^bool,
	pick:  ^int,
	index: int,
	id:    u64, // reported to the hook: the widget's id, not the clicked part's
	on:    proc(user: rawptr, id: u64),
	user:  rawptr,
}

@(private) bind :: proc(ui: ^bf.UI, s: ^bf.Style, id: u64, flag: ^bool = nil, pick: ^int = nil, index := 0) {
	b := bf.frame_new(ui, Bind)
	b^ = {flag, pick, index, id, s.on_click, s.user}
	s.on_click = nil // bind_click calls it with the widget's id.
	hook(ui, s, b, on_click = bind_click)
}

@(private) bind_click :: proc(user: rawptr, _: u64) {
	b := cast(^Bind)user
	if b.flag != nil do b.flag^ = !b.flag^
	if b.pick != nil do b.pick^ = b.index
	if b.on != nil do b.on(b.user, b.id)
}

// The caller's pointer when there is one, else state kept under id, created as initial. A default for
// initial cannot name the polymorphic T, so callers pass the zero value.
@(private) kept_or :: proc(ui: ^bf.UI, id: u64, ptr: ^$T, initial: T) -> ^T {
	if ptr != nil do return ptr
	kept, created := bf.keep(ui, id, T)
	if created do kept^ = initial
	return kept
}
