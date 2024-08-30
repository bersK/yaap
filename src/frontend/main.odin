package frontend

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

main :: proc() {
	default_allocator := context.allocator
	tracking_allocator: mem.Tracking_Allocator
	mem.tracking_allocator_init(&tracking_allocator, default_allocator)
	context.allocator = mem.tracking_allocator(&tracking_allocator)

	mode: int = 0
	when ODIN_OS == .Linux || ODIN_OS == .Darwin {
		mode = os.S_IRUSR | os.S_IWUSR | os.S_IRGRP | os.S_IROTH
	}

	logh, logh_err := os.open("log.txt", (os.O_CREATE | os.O_TRUNC | os.O_RDWR), mode)

	if logh_err == os.ERROR_NONE {
		os.stdout = logh
		os.stderr = logh
	}

	logger :=
		logh_err == os.ERROR_NONE ? log.create_file_logger(logh) : log.create_console_logger()
	context.logger = logger
	defer if logh_err == os.ERROR_NONE {
		log.destroy_file_logger(logger)
	}

	rl.SetConfigFlags({.WINDOW_RESIZABLE})
	rl.InitWindow(1400, 800, "YAAP - Yet Another Atlas Packer")
	defer rl.CloseWindow()
	rl.SetWindowMinSize(1400, 800)

	for !rl.WindowShouldClose() {
		update()
		draw()

		for b in tracking_allocator.bad_free_array {
			log.error("Bad free at: %v", b.location)
		}

		clear(&tracking_allocator.bad_free_array)

		free_all(context.temp_allocator)
	}

	for key, value in tracking_allocator.allocation_map {
		log.error("%v: Leaked %v bytes\n", value.location, value.size)
	}

	mem.tracking_allocator_destroy(&tracking_allocator)
}

update :: proc() {
	// Update the width/height
	win_info := &g_mem.window_info
	win_info.w = f32(rl.GetScreenWidth())
	win_info.h = f32(rl.GetScreenHeight())
	win_info.height_scaled = win_info.h / scaling
	win_info.width_scaled = win_info.w / scaling

	// Update the virtual mouse position (needed for GUI interaction to work properly for instance)
	mouse_scale := 1 / scaling
	rl.SetMouseScale(mouse_scale, mouse_scale)

	if g_mem.should_open_file_dialog {
		open_file_dialog()
	}
}

draw :: proc() {
	rl.BeginDrawing()
	defer rl.EndDrawing()

	rl.ClearBackground(rl.BLACK)

	draw_screen_ui()

	if g_mem.should_render_atlas {
		draw_screen_target()
	}

	free_all(context.temp_allocator)
}

ui_camera :: proc() -> rl.Camera2D {
	return {zoom = scaling}
}

draw_screen_ui :: proc() {
	rl.BeginMode2D(ui_camera())
	defer rl.EndMode2D()

	draw_atlas_settings_and_preview()
}

pick_sources :: proc() {
	g_mem.should_open_file_dialog = true
	g_mem.source_location_type = .SourceFiles
}

pick_output :: proc() {
	g_mem.should_open_file_dialog = true
	g_mem.source_location_type = .OutputFolder
}

pack_atlas :: proc() {
	g_mem.should_render_atlas = true
}

save :: proc() {
	generator.save_output(
		g_mem.output_folder_path,
		g_mem.atlas_metadata,
		g_mem.atlas_render_texture_target,
	)
}

save_to :: proc() {
	// if output_folder, ok := g_mem.output_folder_path.(string); ok {
	// 	generator.save_metadata_simple(output_folder, g_mem.atlas_metadata, nil, nil, nil)
	// }
}

draw_screen_target :: proc() {
	atlas_render_target := &g_mem.atlas_render_texture_target

	rl.BeginTextureMode(atlas_render_target^)
	defer rl.EndTextureMode()

	atlas_entries: [dynamic]generator.AtlasEntry
	delete(atlas_entries)

	if files, ok := g_mem.source_files_to_pack.([]string); ok {
		generator.unmarshall_aseprite_files(files, &atlas_entries)
	} else {
		log.error("No source folder or files set! Can't pack the void!!!")
		g_mem.should_render_atlas = false
		return
	}

	atlas: rl.Image = rl.GenImageColor(g_mem.atlas_render_size, g_mem.atlas_render_size, rl.BLANK)
	// defer rl.UnloadImage(atlas)

	padding_x :=
		g_mem.packer_settings.pixel_padding_x_int if g_mem.packer_settings.padding_enabled else 0
	padding_y :=
		g_mem.packer_settings.pixel_padding_y_int if g_mem.packer_settings.padding_enabled else 0

	g_mem.atlas_metadata = generator.pack_atlas_entries(
		atlas_entries[:],
		&atlas,
		padding_x,
		padding_y,
	)

	// OpenGL's Y buffer is flipped
	rl.ImageFlipVertical(&atlas)
	// rl.UnloadTexture(atlas_render_target.texture)
	log.info("Packed everything!")
	atlas_render_target.texture = rl.LoadTextureFromImage(atlas)

	g_mem.should_render_atlas = false
	g_mem.atlas_render_has_preview = true
}

draw_atlas_settings_and_preview :: proc() {
	left_half_rect := rl.Rectangle {
		x      = 0,
		y      = 0,
		width  = cast(f32)g_mem.window_info.width_scaled / 3,
		height = cast(f32)g_mem.window_info.height_scaled,
	}
	right_half_rect := rl.Rectangle {
		x      = cast(f32)g_mem.window_info.width_scaled / 3,
		y      = 0,
		width  = cast(f32)(g_mem.window_info.width_scaled / 3) * 2,
		height = cast(f32)g_mem.window_info.height_scaled,
	}
	rl.DrawRectangleRec(left_half_rect, rl.WHITE)
	rl.DrawRectangleRec(right_half_rect, rl.MAROON)

	@(static)
	spinner_edit_mode: bool

	small_offset := 10 * scaling
	big_offset := 30 * scaling
	elements_height: f32 = 0

	rl.GuiPanel(left_half_rect, "Atlas Settings")
	elements_height += small_offset / 2

	@(static)
	SettingsDropBoxEditMode: bool
	@(static)
	SettingsDropdownBoxActive: i32

	elements_height += small_offset + 5 * scaling

	rl.GuiLabel(
		{x = small_offset, y = elements_height, width = left_half_rect.width},
		"Atlas Size",
	)
	elements_height += small_offset / 2

	@(static)
	dropdown_resolution_edit_mode: bool
	@(static)
	dropdown_resolution_mode: i32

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
			g_mem.atlas_render_size = 256 * auto_cast math.pow(2, f32(dropdown_resolution_mode))
		}
		rl.GuiUnlock()
	}
	elements_height += small_offset * 2


	// General Options
	if SettingsDropdownBoxActive == 0 {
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
				&g_mem.packer_settings.padding_enabled,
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
					&g_mem.packer_settings.pixel_padding_x_int,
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
					&g_mem.packer_settings.pixel_padding_y_int,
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

		// rl.GuiLine({y = elements_height, width = left_half_rect.width}, "Actions")
		// elements_height += small_offset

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
				pick_sources()
			}

			pick_output_rect := rl.Rectangle {
				x      = left_half_rect.width / 2,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(pick_output_rect, "Pick Output") {
				pick_output()
			}
			elements_height += small_offset * 2

			pack_atlas_rect := rl.Rectangle {
				x      = small_offset,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(pack_atlas_rect, "Pack Atlas") {
				pack_atlas()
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
				save()
			}

			save_to_rect := rl.Rectangle {
				x      = left_half_rect.width / 2,
				y      = elements_height,
				width  = left_half_rect.width / 2 - small_offset,
				height = small_offset,
			}
			if rl.GuiButton(save_to_rect, "Save To...") {
				save_to()
			}
			elements_height += small_offset * 2
		}

	}

	// Packing Options
	if SettingsDropdownBoxActive == 1 {

		@(static)
		active_tab: i32
		tabs: []cstring = {"One", "Two", "Three"}
		rl.GuiTabBar(
			{x = small_offset, y = elements_height, width = 100, height = small_offset},
			&tabs[0],
			auto_cast len(tabs),
			&active_tab,
		)
	}

	// Save Options
	if SettingsDropdownBoxActive == 2 {

	}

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
	if !g_mem.atlas_render_has_preview {
		rl.GuiDummyRec(preview_rect, "PREVIEW")
	} else {
		// rl.DrawRectangleRec(preview_rect, rl.WHITE)
		bg_texture := g_mem.atlas_checked_background.texture
		rl.DrawTexturePro(
			bg_texture,
			{width = auto_cast bg_texture.width, height = auto_cast bg_texture.height},
			preview_rect,
			{},
			0,
			rl.WHITE,
		)
		// preview_rect.x +=
		// 10;preview_rect.y += 10;preview_rect.height -= 20;preview_rect.width -= 20
		atlas_texture := g_mem.atlas_render_texture_target.texture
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

open_file_dialog :: proc() {
	switch g_mem.source_location_type {
	case .SourceFiles:
		// `open_file_dialog` returns a single cstring with one or more paths, divided by a separator ('|'),
		// https://github.com/native-toolkit/libtinyfiledialogs/blob/master/tinyfiledialogs.c#L2706
		file_paths_conc := cstring(
			diag.open_file_dialog(
				"Select source files",
				cstring(&g_mem.file_dialog_text_buffer[0]),
				0,
				nil,
				"",
				1,
			),
		)
		if len(file_paths_conc) > 0 {
			// todo(stefan): Currently we're not doing any checks if the filepaths are valid at all,
			// this should be fine because it's returned by the OS' file picker but who knows...
			source_files_to_pack := strings.clone_from_cstring(file_paths_conc, context.allocator)
			g_mem.source_files_to_pack = strings.split(source_files_to_pack, "|")

			log.info(g_mem.source_files_to_pack)
		} else {
			log.error("No files were selected!")
		}

	case .SourceFolder:
		file := cstring(
			diag.select_folder_dialog(
				"Select source folder",
				cstring(&g_mem.file_dialog_text_buffer[0]),
			),
		)
		if len(file) > 0 {
			g_mem.source_location_to_pack = strings.clone_from_cstring(file)
			log.info(g_mem.source_location_to_pack)
		} else {
			log.error("Got an empty path from the file dialog!")
		}

	case .OutputFolder:
		file := cstring(
			diag.select_folder_dialog(
				"Select source folder",
				cstring(&g_mem.file_dialog_text_buffer[0]),
			),
		)
		if len(file) > 0 {
			g_mem.output_folder_path = strings.clone_from_cstring(file)
			log.info(g_mem.output_folder_path)
		} else {
			log.error("Got an empty path from the file dialog!")
		}

	case .SaveFileAs:
		file_path: cstring
		patterns: []cstring = {"*.png"}
		if default_path, ok := g_mem.output_folder_path.(string); ok {
			default_path_filename := strings.concatenate(
				{default_path, generator.OS_FILE_SEPARATOR, "atlas.png"},
			)
			default_path_to_save: cstring = strings.clone_to_cstring(default_path_filename)
			file_path = cstring(
				diag.save_file_dialog(
					"Save as...",
					default_path_to_save,
					1,
					&patterns[0],
					"Atlas",
				),
			)
		} else {
			file_path = cstring(diag.save_file_dialog("Save as...", "", 1, &patterns[0], "Atlas"))
		}
		if file_path != nil {
			generator.save_output(
				g_mem.output_folder_path,
				g_mem.atlas_metadata,
				g_mem.atlas_render_texture_target,
			)
		}
	}


	g_mem.should_open_file_dialog = false
}

clear_atlas_data :: proc() {
	if metadata, ok := g_mem.atlas_metadata.([dynamic]generator.SpriteAtlasMetadata); ok {
		delete(metadata)
	}
	g_mem.atlas_render_has_preview = false
}
