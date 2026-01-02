package frontend

import generator "../generator"
import rl "vendor:raylib"

PIXEL_WINDOW_HEIGHT :: 180

ui_scaling: f32 = 2

@(rodata)
ATLAS_RENDER_SIZES := []i32{256, 512, 1024, 2048, 4096}

FileDialogType :: enum {
	SourceFiles,
	OutputFolder,
}

WindowInformation :: struct {
	w:             f32,
	h:             f32,
	width_scaled:  f32,
	height_scaled: f32,
}
window_info: WindowInformation

MonitorInformation :: struct {
	max_width:  f32,
	max_height: f32,
}
monitor_info: MonitorInformation

PackerSettings :: struct {
	atlas_size_x:        i32,
	atlas_size_y:        i32,
	pixel_padding_x_int: i32,
	pixel_padding_y_int: i32,
	padding_enabled:     bool,
	output_json:         bool,
	output_odin:         bool,
}
packer_settings: PackerSettings

// Where the output files will be written (atlas.png json output, etc)
output_folder_path: Maybe(string)
// If a folder was chosen as input - the path
source_files_to_pack: Maybe([]string)

Atlas :: struct {
	render_texture_target: rl.RenderTexture2D,
	checked_background:    rl.RenderTexture2D,
	render_has_preview:    bool,
	render_size:           i32,
	metadata:              Maybe([dynamic]generator.SpriteAtlasMetadata),
}
atlas: Atlas
