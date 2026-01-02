package frontend

import "base:runtime"
import "core:c/libc"
import "core:fmt"
import "core:log"
import "core:math"
import "core:mem"
import "core:mem/virtual"
import "core:os"
import "core:strings"
import rl "vendor:raylib"

import diag "../../vendors/dialog"
import generator "../generator"

should_pack_atlas_and_render: bool

main :: proc() {
	default_allocator := context.allocator
	tracking_allocator: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracking_allocator, default_allocator)
	context.allocator = mem.tracking_allocator(&tracking_allocator)

	context.logger = log.create_console_logger()
	{
		init()

		defer cleanup()

		for !rl.WindowShouldClose() {
			update()
			draw()

			for b in tracking_allocator.bad_free_array {
				log.errorf("Bad free at: %v", b.location)
			}

			clear(&tracking_allocator.bad_free_array)

			free_all(context.temp_allocator)
		}
	}
	log.destroy_console_logger(context.logger)

	for key, value in tracking_allocator.allocation_map {
		log.errorf("%v: Leaked %v bytes\n", value.location, value.size)
	}
	mem.tracking_allocator_destroy(&tracking_allocator)
}

init :: proc() {
	atlas_render_size = ATLAS_RENDER_SIZES[0]

	rl.SetConfigFlags({.WINDOW_RESIZABLE})
	rl.InitWindow(1400, 800, "YAAP - Yet Another Atlas Packer")
	rl.SetWindowMinSize(1400, 800)
	rl.SetTraceLogCallback(rl_log)
}

cleanup :: proc() {
	log.info("Bye")
	rl.CloseWindow()
}

update :: proc() {
	// Update the width/height
	win_info := &window_info
	win_info.w = f32(rl.GetScreenWidth())
	win_info.h = f32(rl.GetScreenHeight())
	win_info.height_scaled = win_info.h / scaling
	win_info.width_scaled = win_info.w / scaling

	// Update the virtual mouse position (needed for GUI interaction to work properly for instance)
	mouse_scale := 1 / scaling
	rl.SetMouseScale(mouse_scale, mouse_scale)
}

draw :: proc() {
	rl.BeginDrawing()
	defer rl.EndDrawing()

	rl.ClearBackground(rl.BLACK)

	draw_screen_ui()

	if should_pack_atlas_and_render {
		pack_atlas_and_render()
	}

	free_all(context.temp_allocator)
}

ui_camera :: proc() -> rl.Camera2D {
	return {zoom = scaling}
}

draw_screen_ui :: proc() {
	rl.BeginMode2D(ui_camera())

	draw_settings_and_preview()

	rl.EndMode2D()
}

save_atlas_to_file :: proc() {
	generator.save_output(output_folder_path, atlas_metadata, atlas_render_texture_target)
}

save_to_atlas_to_file :: proc() {
	open_file_dialog(.OutputFolder)
	save_atlas_to_file()
}

pack_atlas_and_render :: proc() {
	atlas_render_target := &atlas_render_texture_target

	rl.BeginTextureMode(atlas_render_target^)
	defer rl.EndTextureMode()

	atlas_entries: [dynamic]generator.AtlasEntry
	delete(atlas_entries)

	if files, ok := source_files_to_pack.([]string); ok {
		generator.unmarshall_aseprite_files(files, &atlas_entries)
	} else {
		log.error("No source folder or files set! Can't pack the void!!!")
		should_pack_atlas_and_render = false
		return
	}

	atlas: rl.Image = rl.GenImageColor(atlas_render_size, atlas_render_size, rl.BLANK)
	// defer rl.UnloadImage(atlas)

	padding_x := packer_settings.pixel_padding_x_int if packer_settings.padding_enabled else 0
	padding_y := packer_settings.pixel_padding_y_int if packer_settings.padding_enabled else 0

	atlas_metadata = generator.pack_atlas_entries(atlas_entries[:], &atlas, padding_x, padding_y)

	// OpenGL's Y buffer is flipped
	rl.ImageFlipVertical(&atlas)
	// rl.UnloadTexture(atlas_render_target.texture)
	log.info("Packed everything!")
	atlas_render_target.texture = rl.LoadTextureFromImage(atlas)

	should_pack_atlas_and_render = false
	atlas_render_has_preview = true
}

draw_settings_and_preview :: proc() {
	left_half_rect := rl.Rectangle {
		x      = 0,
		y      = 0,
		width  = cast(f32)window_info.width_scaled / 3,
		height = cast(f32)window_info.height_scaled,
	}
	right_half_rect := rl.Rectangle {
		x      = cast(f32)window_info.width_scaled / 3,
		y      = 0,
		width  = cast(f32)(window_info.width_scaled / 3) * 2,
		height = cast(f32)window_info.height_scaled,
	}
	rl.DrawRectangleRec(left_half_rect, rl.WHITE)
	rl.DrawRectangleRec(right_half_rect, rl.MAROON)

	@(static) spinner_edit_mode: bool

	small_offset := 10 * scaling
	big_offset := 30 * scaling
	elements_height: f32 = 0

	rl.GuiPanel(left_half_rect, "Atlas Settings")
	elements_height += small_offset / 2

	@(static) settings_dropdown_box_active_idx: i32

	elements_height += small_offset + 5 * scaling

	rl.GuiLabel(
		{x = small_offset, y = elements_height, width = left_half_rect.width},
		"Atlas Size",
	)
	elements_height += small_offset / 2

	@(static) dropdown_resolution_edit_mode: bool
	@(static) dropdown_resolution_mode: i32

	dropdown_rect := rl.Rectangle {
		x      = small_offset,
		y      = elements_height,
		width  = left_half_rect.width - small_offset * 2,
		height = small_offset,
	}
	// Because we want to render this ontop of everything else, we can just 'defer' it at the end of the draw function
	defer {
		if dropdown_resolution_edit_mode {rl.GuiLock()}

		if rl.GuiDropdownBox(
			dropdown_rect,
			"256x;512x;1024x;2048x;4096x",
			&dropdown_resolution_mode,
			dropdown_resolution_edit_mode,
		) {
			dropdown_resolution_edit_mode = !dropdown_resolution_edit_mode
			atlas_render_size =
				ATLAS_RENDER_SIZES[max(i32(len(ATLAS_RENDER_SIZES) - 1), dropdown_resolution_mode)]
		}
		rl.GuiUnlock()
	}
	elements_height += small_offset * 2

	// General Options
	if settings_dropdown_box_active_idx == 0 {
		padding_settings_y := elements_height
		{
			defer {
				padding_settings_rect := rl.Rectangle {
					x      = small_offset / 2,
					y      = padding_settings_y,
					width  = left_half_rect.width - small_offset,
					height = elements_height - padding_settings_y,
				}
				rl.GuiGroupBox(padding_settings_rect, "Padding Settings")
			}
			elements_height += small_offset

			enable_padding_rect := rl.Rectangle {
				x      = small_offset,
				y      = elements_height,
				width  = small_offset,
				height = small_offset,
			}
			rl.GuiCheckBox(
				enable_padding_rect,
				"  Enable padding",
				&packer_settings.padding_enabled,
			)
			elements_height += small_offset * 2

			// Padding X spinner and label
			{
				padding_x_spinner_rect := rl.Rectangle {
					x      = small_offset,
					y      = elements_height,
					width  = big_offset * 2,
					height = small_offset,
				}
				padding_x_spinner := rl.GuiSpinner(
					padding_x_spinner_rect,
					"",
					&packer_settings.pixel_padding_x_int,
					0,
					10,
					spinner_edit_mode,
				)
				if (padding_x_spinner) > 0 {
					spinner_edit_mode = !spinner_edit_mode
				}
				rl.GuiLabel(
					{
						x = (small_offset * 2) + big_offset * 2,
						y = elements_height,
						width = big_offset,
						height = small_offset,
					},
					"Padding X",
				)
			}
			elements_height += small_offset * 2

			// Padding Y spinner and label
			{
				padding_y_spinner_rect := rl.Rectangle {
					x      = small_offset,
					y      = elements_height,
					width  = big_offset * 2,
					height = small_offset,
				}
				padding_y_spinner := rl.GuiSpinner(
					padding_y_spinner_rect,
					"",
					&packer_settings.pixel_padding_y_int,
					0,
					10,
					spinner_edit_mode,
				)
				if (padding_y_spinner) > 0 {
					spinner_edit_mode = !spinner_edit_mode
				}
				rl.GuiLabel(
					{
						x = (small_offset * 2) + big_offset * 2,
						y = elements_height,
						width = big_offset,
						height = small_offset,
					},
					"Padding Y",
				)
			}
			elements_height += small_offset * 2

		}
		elements_height += small_offset

		{
			actions_label_y := elements_height

			defer {
				actions_rect := rl.Rectangle {
					x      = small_offset / 2,
					y      = actions_label_y,
					width  = left_half_rect.width - small_offset,
					height = elements_height - actions_label_y,
				}
				rl.GuiGroupBox(actions_rect, "Actions")
			}
			elements_height += small_offset

			pick_sources_rect := rl.Rectangle {
				x      = small_offset,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(pick_sources_rect, "Pick Source(s)") {
				open_file_dialog(.SourceFiles)
			}

			pick_output_rect := rl.Rectangle {
				x      = left_half_rect.width / 2,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(pick_output_rect, "Pick Output") {
				open_file_dialog(.OutputFolder)
			}
			elements_height += small_offset * 2

			pack_atlas_rect := rl.Rectangle {
				x      = small_offset,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(pack_atlas_rect, "Pack Atlas") {
				should_pack_atlas_and_render = true
			}

			clear_atlas_rect := rl.Rectangle {
				x      = left_half_rect.width / 2,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(clear_atlas_rect, "Clear Atlas") {
				clear_atlas_data()
			}
			elements_height += small_offset * 2

			save_rect := rl.Rectangle {
				x      = small_offset,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(save_rect, "Save") {
				save_atlas_to_file()
			}

			save_to_rect := rl.Rectangle {
				x      = left_half_rect.width / 2,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(save_to_rect, "Save To...") {
				save_to_atlas_to_file()
			}
			elements_height += small_offset * 2
		}

	}

	// Packing Options
	if settings_dropdown_box_active_idx == 1 {

		@(static) active_tab: i32
		tabs: []cstring = {"One", "Two", "Three"}
		rl.GuiTabBar(
			{x = small_offset, y = elements_height, width = 100, height = small_offset},
			&tabs[0],
			auto_cast len(tabs),
			&active_tab,
		)
	}

	// Save Options
	// if settings_dropdown_box_active_idx == 2 {
	// }

	elements_height = 0
	rl.GuiPanel(right_half_rect, "Atlas Preview")
	short_edge := min(
		right_half_rect.height - big_offset * 1.5,
		right_half_rect.width - big_offset * 1.5,
	)
	preview_rect := rl.Rectangle {
		x      = (right_half_rect.width / 2 + right_half_rect.x) - (short_edge / 2),
		y      = (right_half_rect.height / 2 + right_half_rect.y) - (short_edge / 2),
		width  = short_edge,
		height = short_edge,
	}
	if !atlas_render_has_preview {
		rl.GuiDummyRec(preview_rect, "PREVIEW")
	} else {
		// rl.DrawRectangleRec(preview_rect, rl.WHITE)
		bg_texture := atlas_checked_background.texture
		rl.DrawTexturePro(
			bg_texture,
			{width = auto_cast bg_texture.width, height = auto_cast bg_texture.height},
			preview_rect,
			{},
			0,
			rl.WHITE,
		)
		atlas_texture := atlas_render_texture_target.texture
		rl.DrawTexturePro(
			atlas_texture,
			{width = auto_cast atlas_texture.width, height = auto_cast -atlas_texture.height},
			preview_rect,
			{0, 0},
			0,
			rl.WHITE,
		)
	}
}

open_file_dialog :: proc(dialog_type: FileDialogType) {
	switch dialog_type {
	case .SourceFiles:
		// `open_file_dialog` returns a single cstring with one or more paths divided by a separator ('|'),
		// https://github.com/native-toolkit/libtinyfiledialogs/blob/master/tinyfiledialogs.c#L2706
		file_paths_conc := cstring(
			diag.open_file_dialog("Select source files", nil, 0, nil, "", 1),
		)
		if len(file_paths_conc) > 0 {
			// todo(stefan): We're assuming the filepaths returned libtinydialog are valid...
			source_files := strings.clone_from_cstring(file_paths_conc, context.allocator)
			source_files_to_pack = strings.split(source_files, "|")

			log.info(source_files_to_pack)
		} else {
			log.error("No files were selected!")
		}

	case .OutputFolder:
		file := cstring(diag.select_folder_dialog("Select source folder", nil))
		if len(file) > 0 {
			output_folder_path = strings.clone_from_cstring(file)
			log.info(output_folder_path)
		} else {
			log.error("Got an empty path from the file dialog!")
		}
	}
}

clear_atlas_data :: proc() {
	if metadata, ok := atlas_metadata.([dynamic]generator.SpriteAtlasMetadata); ok {
		delete(metadata)
	}
	atlas_render_has_preview = false
}
logger: log.Logger
rl_log_buf: []byte
rl_log :: proc "c" (logLevel: rl.TraceLogLevel, text: cstring, args: ^libc.va_list) {
	context = runtime.default_context()
	context.logger = logger

	level: log.Level
	switch logLevel {
	case .TRACE, .DEBUG:
		level = .Debug
	case .ALL, .NONE, .INFO:
		level = .Info
	case .WARNING:
		level = .Warning
	case .ERROR:
		level = .Error
	case .FATAL:
		level = .Fatal
	}

	if level < logger.lowest_level {
		return
	}

	if rl_log_buf == nil {
		rl_log_buf = make([]byte, 1024)
	}

	defer mem.zero_slice(rl_log_buf)

	n: int
	for {
		va := args
		n = int(libc.vsnprintf(raw_data(rl_log_buf), len(rl_log_buf), text, va))
		if n < len(rl_log_buf) do break
		log.infof("Resizing raylib log buffer from %m to %m", len(rl_log_buf), len(rl_log_buf) * 2)
		rl_log_buf, _ = mem.resize_bytes(rl_log_buf, len(rl_log_buf) * 2)
	}

	formatted := string(rl_log_buf[:n])
	log.log(level, formatted)
}
