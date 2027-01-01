
package pmacs

/*  EPISODE 0. (prologue, part 1)
    -----------------------------
    imports and type definitions.... 
*/

import "base:runtime"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:strings"
import "core:unicode/utf8"
import "core:log"
import "core:path/filepath"

import vmem  "core:mem/virtual"
import os    "core:os"
import ed    "core:text/edit"
import rl    "vendor:raylib"
import rlgl  "vendor:raylib/rlgl"

import peg   "pegasus/lib"
import memo  "pegasus/lib/memo"
import porth "porth"

/* --- EDITOR RELATED TYPES --- */
Editor :: struct {
    font: rl.Font,

    buffers: map[string]^Buffer,
    splits: [dynamic]Split,
    active_split,drag_split,resize_split: Split_Id,
    cursor_blink: bool,
    pan_anchor: rl.Vector2,

    // PMACS is a modal editor, just like Vim, though you define the modes via PORTH
    modes: map[string]^Mode,
    active_mode: ^Mode,

    grammars: map[string]^Grammar,
    syntax_shaders: [dynamic]Syntax_Shader,

    kernel: Kernel,
    words_that_run_every_frame: [dynamic]^Word,
    path_to_plugin: string,
    cached_config: string,

    /* TEXT SHADER (not customizable, pls) */
    text_shader: rl.Shader,

    /* MODELINE SHADER */
    modeline_shader: rl.Shader,
    modeline_shader_time_loc,
    modeline_shader_res_loc,
    modeline_shader_origin_loc,
    modeline_shader_active_loc: i32,

    /* BACKGROUND SHADER */
    bg_shader: rl.Shader,
    bg_shader_time_loc,
    bg_shader_res_loc,
    bg_shader_origin_loc,
    bg_shader_cam_target_loc,
    bg_shader_cam_zoom_loc,
    bg_shader_cursor_loc,
    bg_shader_active_loc: i32,
}

Buffer :: struct {
    name: string,
    state: ed.State,
    target_x: f32,
    builder: strings.Builder,

    // cache the lines for perf
    lines: [dynamic]int,
    lines_dirty: bool,

    grammar: ^Grammar,
    captures: ^memo.Capture,
    dirty: bool,
    spans: [dynamic]Style_Span,
    // cull the parsing for perf
    parse_offset,parse_line_start,parse_line_end: int,

    // this is where parse info goes
    arena: vmem.Arena,
}
PARSE_WINDOW_LINES :: 500
PARSE_WINDOW_MARGIN :: 100

Split :: struct {
    buffer: ^Buffer,
    modeline_text: string,
    modeline_offset: f32, // for scroll
    camera: rl.Camera2D,

    area: rl.Rectangle,

    children: [2]Split_Id, // this is a FLAT TREE (into Editor.splits) btw, insane.....
    horizontal: bool,
    ratio: f32,
}
Split_Id :: int

Keybind :: struct {
    ctrl,shift:  bool,
    key: rl.KeyboardKey,
    word: ^Word,
    repeat: bool,
}

Mode :: struct {
    name: string,
    parent: ^Mode,
    bindings: [dynamic]Keybind,
    insert_text: bool,
}

Grammar :: struct {
    name: string,
    code: peg.Code,
    capture_names: map[int]string,
    arena: vmem.Arena,
}

Style_Span :: struct {
    start,end: int,
    color: rl.Color,
    shader: Syntax_Shader_Id,
    bounds: rl.Rectangle,
}
Syntax_Shader_Id :: int
NO_GLSL_STYLE :: Syntax_Shader_Id(0)

// style with css? nah we style with glsl.
Syntax_Shader :: struct {
    glsl: rl.Shader,
    /* SHADER LOCS */
    time,
    origin,
    size,
    resolution,
    camera_zoom,
    seed: i32,
}

/* --- KERNEL RELATED TYPES --- */
Kernel :: struct {
    editor: ^Editor,
    syscalls: [dynamic]Syscall,
    dictionary: map[string]^Word,
    modules: [dynamic]^Module,
    pending_modules: [dynamic]^Module,
    current_module: ^Module,
    failed: bool,
}

Module :: struct {
    kernel: ^Kernel,
    gen: porth.x86_Generator, // PORTH is a JIT compiled language to x86, FYI
                              // TODO: porting this to MacOS is gonna be a pain.......
    pending_proc: u64,
    running: bool,
    words: map[string]^Word,
    program: string,

    arena: vmem.Arena,
    allocator: runtime.Allocator,
}
/*  THIS IS THE ONLY GLOBAL VARIABLE IN THIS PROGRAM
    not that global variables are bad or that I'm trying to avoid them...
*/
Registry: map[^porth.x86_Jit]^Module

Word :: struct {
    module: ^Module,
    proc_id: u64,
    is_command: bool,
}

Syscall :: struct {
    name: string,
    params: string,
    argc: int,
    word: Native_Word,
    return_type: string,
}
Native_Word :: #type proc(kernel: ^Kernel, args: []u64) -> u64

/*  EPISODE 0 (part 2)
    ------------------
    these are the constants the editor uses
    if you don't like them... or don't like that they're hardcoded...
    then fork the editor and change it urself
*/
WINDOW_WIDTH       :: 1280
WINDOW_HEIGHT      :: 720
FONT_SIZE          :: 48.0
FONT_SPACING       :: 2.0
MODELINE_FONT_SIZE :: 32.0
MODELINE_HEIGHT    :: 40
RESIZE_MARGIN      :: 7.0
BG_COLOR           :: rl.BLACK
SELECT_COLOR       :: rl.ORANGE
CURSOR_BLINK_RATE  :: 0.5
CAMERA_SPEED       :: 5.0
DEADZONE_X         :: 0.25
DEADZONE_Y         :: 0.25
FONT_PATH          :: "./jetbrains.ttf"
ADDITIONAL_CHARSET :: "āēīōūȳĀĒĪŌŪȲ" // lingua brevis support

TEXT_SHADER :: `
#version 330
in vec2 fragTexCoord;
in vec4 fragColor;
uniform sampler2D texture0;
uniform vec4 colDiffuse;
out vec4 finalColor;
void main() {
    float d = texture(texture0, fragTexCoord).a - 0.5;
    float aa = max(fwidth(d) * 0.5, 0.0001);
    float coverage = smoothstep(-aa, aa, d);
    vec4 color = fragColor * colDiffuse;
    finalColor = vec4(color.rgb, color.a * coverage);
}
`

SCRATCH_PREFIX :: `
proc scratch in
    // write your porth here!!!
    `
SCRATCH_STARTING_TEXT :: SCRATCH_PREFIX + "\nend\n"

PORTH_MODULE_ENTRY :: `
proc __pmacs_command in end
proc main in
    %d syscall0
    cast(addr)
    call-like __pmacs_command
end
`

/*  EPISODE I.
    ----------
    I am really embracing the "Emacs is an OS" philosophy.
    The idea is that any ODIN code exists just to expose these primitives/builtins (whatever you wanna call em)
    I call them "syscalls" and they do things, like moving the cursor or compiling and providing a shader
    
    so far there is only 1 syscall that is not dynamically generated and explicitly handled in `syscall_handler`
    which is `DISPATCH`
    anything at or above syscall 1000 is automatically assigned in `define_kernel`
*/
DISPATCH :: 100
AUTO_GENERATED_SYSCALL_BASE :: 1000

EDITOR_COMMANDS :: [?]struct {
    name: string,
    command: ed.Command,
} /* BASIC functionality provided by Odin's text editor package, assigned to syscall words */ {
    {"left",              .Left},
    {"right",             .Right},
    {"up",                .Up},
    {"down",              .Down},

    {"select_left",       .Select_Left},
    {"select_right",      .Select_Right},
    {"select_up",         .Select_Up},
    {"select_down",       .Select_Down},

    {"word_left",         .Word_Left},
    {"word_right",        .Word_Right},
    {"select_word_left",  .Select_Word_Left},
    {"select_word_right", .Select_Word_Right},

    {"line_start",        .Line_Start},
    {"line_end",          .Line_End},
    {"select_line_start", .Select_Line_Start},
    {"select_line_end",   .Select_Line_End},
    {"select_hard_line",  .Select_Hard_Line},

    {"backspace",         .Backspace},
    {"delete",            .Delete},
    {"delete_word_left",  .Delete_Word_Left},
    {"delete_word_right", .Delete_Word_Right},

    {"new_line",          .New_Line},
    {"select_all",        .Select_All},
    {"copy",              .Copy},
    {"cut",               .Cut},
    {"paste",             .Paste},
    {"undo",              .Undo},
    {"redo",              .Redo},
}

define_kernel :: proc(editor: ^Editor, kernel: ^Kernel, allocator := context.allocator) {
    kernel.editor = editor
    kernel.syscalls = make([dynamic]Syscall)
    kernel.dictionary = make(map[string]^Word)
    kernel.modules = make([dynamic]^Module)
    kernel.pending_modules = make([dynamic]^Module)
    Registry = make(map[^porth.x86_Jit]^Module)

    /*  This is probably the most important syscall 
        (it's got the two underscores cause you are not meant to use it, it's just used internally)
        the `editor_command` Odin procedure sets up all the bullsh*t required for vertical cursor movement 
        and calls the `ed.perform_command` which gives PMACS its text editing ability 

        maybe I should write my own text editor API that is more optimized
    */
    define_syscall(kernel, "__editor_command", "int", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        editor_command(kernel.editor, ed.Command(args[0]))
        return 0
    })

    /*  the other ridiculously important word..
    */
    define_syscall(kernel, "run_as_temp_module", "int ptr", "bool", proc(kernel: ^Kernel, args: []u64) -> u64 {
        source := porth_string(args[0], args[1])
        // build the temp module
        b := strings.builder_make(context.temp_allocator)
        strings.write_string(&b, kernel.editor.cached_config)
        strings.write_string(&b, "\n\nproc __temp_module in\n")
        strings.write_string(&b, source)
        strings.write_string(&b, "\nend\n")
        module, ok := create_module(kernel, strings.to_string(b))
        if !ok {
            return 0
        }

        word, found := module.words["__temp_module"]
        if !found || !word.is_command {
            unload_module(module)
            return 0
        }
        module.pending_proc = word.proc_id
        append(&kernel.pending_modules, module)
        return 1
    })

    /*  this syscall is like `bind` but it "binds" it to the main function
        so it runs every frame.
    */
    define_syscall(kernel, "register_word_to_run_every_frame", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        name := porth_string(args[0], args[1])
        word, found := kernel.dictionary[name]
        if !found || word == nil || !word.is_command {
            return fault(kernel, "nonexistant word `%s` to register for running every frame", name)
        }

        for existing in kernel.editor.words_that_run_every_frame {
            if existing == word {
                return 0
            }
        }
        append(&kernel.editor.words_that_run_every_frame, word)
        return 0
    })

    /*  `bind` and `bind_repeat` are also extremely important
        this assigns the "word" (either a Porth procedure or Odin Native_Word) to a key on your keyboard
        that way when you use your keyboard, things actually happen
    */
    define_syscall(kernel, "bind", "int ptr int ptr int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        return bind(kernel, args, false) 
    })
    define_syscall(kernel, "bind_repeat", "int ptr int ptr int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        return bind(kernel, args, true) 
    })

    /*  These syscalls are just helpers for making your own (vim like?) keybindings/motions */
    define_syscall(kernel, "set_cursor_pos", "int", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        pos := clamp(int(args[0]), 0, len(buffer_text(buffer)))
        buffer.state.selection = { pos, pos }
        buffer.state.moved_vertically = false
        return 0
    })

    define_syscall(kernel, "word_end", "", "", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        state := &buffer.state
        pos, _ := word_end_range(buffer_text(buffer), state.selection[0])
        state.selection = { pos, pos }
        state.moved_vertically = false
        return 0
    })

    define_syscall(kernel, "select_word_end", "", "bool", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        state := &buffer.state
        _, finish := word_end_range(buffer_text(buffer), state.selection[0])
        if finish == state.selection[0] {
            return 0
        }
        state.selection[0] = finish
        state.moved_vertically = false
        return 1
    })

    /*  of course, `bind/bind_repeat` assign to keymaps (I call them "modes") 
        and you'd need to create modes to assign to them, as well as to switch between them
        or maybe you just like breaking your pinky by holding `ctrl` all the time.....
    */
    define_syscall(kernel, "create_mode", "int ptr int ptr bool", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        insert_text := args[0] != 0
        parent_name := porth_string(args[1], args[2])
        name := porth_string(args[3], args[4])

        if name == "" {
            return fault(kernel, "how do you expect to create a mode without a name?")
        }
        if _,exists := kernel.editor.modes[name]; exists {
            return fault(kernel, "mode already exists")
        }

        parent: ^Mode
        if parent_name != "" {
            exists: bool
            parent, exists = kernel.editor.modes[parent_name]
            if !exists {
                return fault(kernel, "nonexistant parent mode `%s`", parent_name)
            }
        }

        mode := new(Mode)
        mode.name = strings.clone(name)
        mode.parent = parent
        mode.insert_text = insert_text
        mode.bindings = make([dynamic]Keybind)
        kernel.editor.modes[mode.name] = mode
        return 0
    })

    define_syscall(kernel, "switch_mode", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        name := porth_string(args[0], args[1])
        mode, exists := kernel.editor.modes[name]
        if !exists {
            return fault(kernel, "nonexistant mode `%s`", name)
        }
        kernel.editor.active_mode = mode 
        return 0
    })

    /* for error messaging */
    define_syscall(kernel, "message", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        message(kernel.editor, porth_string(args[0], args[1]))
        return 0
    })

    define_syscall(kernel, "clear_messages", "", "", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := kernel.editor.buffers["*messages*"]
        ed.clear_all(&buffer.state)
        mark_buffer_dirty(buffer)
        return 0
    })

    /*  for now, I use cursor blink as an indicator that we in insert mode
        which is setup in `plugin/module.porth`
    */
    define_syscall(kernel, "set_cursor_blink", "bool", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        kernel.editor.cursor_blink = args[0] != 0
        return 0
    })

    /*  buffer and split management go hand-in-hand */
    define_syscall(kernel, "switch_buffer", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        name := porth_string(args[0], args[1])
        switch_buffer(kernel.editor, name)
        return 0
    })

    define_syscall(kernel, "set_buffer_text", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        text := cast(string) normalize_crlf_in_place(transmute([]u8) strings.clone(porth_string(args[0], args[1])))
        defer delete(text)
        ed.clear_all(&buffer.state)
        strings.write_string(&buffer.builder, text)
        buffer.state.selection = {0,0}
        buffer.target_x = 0
        mark_buffer_dirty(buffer)
        return 0
    })

    define_syscall(kernel, "insert_text", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        text := porth_string(args[0], args[1])
        ed.input_text(&buffer.state, text)
        mark_buffer_dirty(buffer)
        return 0
    })

    define_syscall(kernel, "focus_split_by_its_buffer_name", "int ptr", "bool", proc(kernel: ^Kernel, args: []u64) -> u64 {
        name := porth_string(args[0], args[1])
        for &split, i in kernel.editor.splits {
            if !is_leaf(&split) {
                continue
            }
            if split.buffer.name == name {
                return u64(switch_split(kernel.editor, i))
            }
        }
        return 0
    })

    define_syscall(kernel, "split", "bool", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        split(kernel.editor, args[0] != 0)
        return 0
    })

    define_syscall(kernel, "unsplit", "", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        unsplit(kernel.editor)
        return 0
    })

    /* these are the modeline related words */
    define_syscall(kernel, "set_modeline_text", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        split := active_split(kernel.editor)
        text := porth_string(args[0], args[1])
        new_text := strings.clone(text)
        delete(split.modeline_text)
        split.modeline_text = new_text
        return 0
    })

    define_syscall(kernel, "set_modeline_shader", "int ptr int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        frag_string := strings.trim_space(porth_string(args[0], args[1]))
        vert_string := strings.trim_space(porth_string(args[2], args[3]))
        vert := strings.clone_to_cstring(vert_string)
        frag := strings.clone_to_cstring(frag_string)
        defer {
            delete(vert)
            delete(frag)
        }

        shader := rl.LoadShaderFromMemory(vert_string != "" ? vert : nil, frag_string != "" ? frag : nil)
        if !rl.IsShaderValid(shader) || shader.id == rlgl.GetShaderIdDefault() {
            return fault(kernel, "invalid shader in `set_modeline_shader`")
        }
        buffer := active_buffer(kernel.editor)
        old := kernel.editor.modeline_shader

        kernel.editor.modeline_shader = shader
        kernel.editor.modeline_shader_time_loc = rl.GetShaderLocation(shader, "time")
        kernel.editor.modeline_shader_res_loc = rl.GetShaderLocation(shader, "resolution")
        kernel.editor.modeline_shader_origin_loc = rl.GetShaderLocation(shader, "origin")
        kernel.editor.modeline_shader_active_loc = rl.GetShaderLocation(shader, "is_active")
        if rl.IsShaderValid(old) {
            rl.UnloadShader(old)
        }
        return 0
    })

    /*  these are arguably the most important syscalls for PMACS in reality
        not necessarily from a technical perspective, but from an objective perspective.... absolutely...
    */
    define_syscall(kernel, "set_background_shader", "int ptr int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        frag_string := strings.trim_space(porth_string(args[0], args[1]))
        vert_string := strings.trim_space(porth_string(args[2], args[3]))
        vert := strings.clone_to_cstring(vert_string)
        frag := strings.clone_to_cstring(frag_string)
        defer {
            delete(vert)
            delete(frag)
        }

        shader := rl.LoadShaderFromMemory(vert_string != "" ? vert : nil, frag_string != "" ? frag : nil)
        if !rl.IsShaderValid(shader) || shader.id == rlgl.GetShaderIdDefault() {
            return fault(kernel, "invalid shader in `set_modeline_shader`")
        }
        buffer := active_buffer(kernel.editor)
        old := kernel.editor.bg_shader

        kernel.editor.bg_shader = shader
        kernel.editor.bg_shader_time_loc = rl.GetShaderLocation(shader, "time")
        kernel.editor.bg_shader_res_loc = rl.GetShaderLocation(shader, "resolution")
        kernel.editor.bg_shader_origin_loc = rl.GetShaderLocation(shader, "origin")
        kernel.editor.bg_shader_cam_target_loc = rl.GetShaderLocation(shader, "camera_target")
        kernel.editor.bg_shader_cam_zoom_loc = rl.GetShaderLocation(shader, "camera_zoom")
        kernel.editor.bg_shader_cursor_loc = rl.GetShaderLocation(shader, "cursor")
        kernel.editor.bg_shader_active_loc = rl.GetShaderLocation(shader, "is_active")
        if rl.IsShaderValid(old) {
            rl.UnloadShader(old)
        }
        return 0
    })

    /*  syntax highlighting, 
        particularly, compiling grammars, generating parsers, and applying parser to a buffer
        I wonder if this can be used for more than just syntax highlighting.....
    */
    define_syscall(kernel, "compile_grammar", "int ptr int ptr", "bool", proc(kernel: ^Kernel, args: []u64) -> u64 {
        source := porth_string(args[0], args[1])
        name := porth_string(args[2], args[3])
        if name == "" {
            return fault(kernel, "no name for grammar provided?")
        }
        if _,exists := kernel.editor.grammars[name]; exists {
            return fault(kernel, "grammar `%s` already exists", name)
        }
        
        grammar := new(Grammar)
        if vmem.arena_init_growing(&grammar.arena) != nil {
            assert(false, "allocation fail, bruh...")
        }
        succ := false
        defer if !succ {
            vmem.arena_destroy(&grammar.arena)
            free(grammar)
        }

        // the PEG compiler "pipeline", I suppose
        context.allocator = vmem.arena_allocator(&grammar.arena)
        pattern, bad_grammar := peg.init_re_compilation(source)
        if bad_grammar {
            log.errorf("invalid grammar `%s`", name)
            return 0
        }
        program, bad_program := peg.compile(pattern)
        if bad_program {
            log.errorf("could not compile grammar `%s`", name)
            return 0
        }
        grammar.code = peg.encode(program)
        grammar.name = strings.clone(name)
        grammar.capture_names = peg.get_capture_names()
        
        kernel.editor.grammars[grammar.name] = grammar
        succ = true
        return 1
    })

    define_syscall(kernel, "set_buffer_grammar", "int ptr", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        name := porth_string(args[0], args[1])

        grammar, found := kernel.editor.grammars[name]
        if !found {
            return fault(kernel, "unknown grammar `%s`", name)
        }
        if buffer.grammar != grammar {
            buffer.captures = nil
            vmem.arena_free_all(&buffer.arena)
            clear(&buffer.spans)
            buffer.grammar = grammar
            buffer.dirty = true
        }
        return 0
    })

    define_syscall(kernel, "buffer_grammar_is", "int ptr", "bool", proc(kernel: ^Kernel, args: []u64) -> u64 {
        name := porth_string(args[0], args[1])
        grammar := active_buffer(kernel.editor).grammar
        if grammar == nil {
            return u64(name == "")
        }
        return u64(grammar.name == name)
    })

    define_syscall(kernel, "parse_buffer", "", "bool", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        buffer.captures = nil
        clear(&buffer.spans)
        vmem.arena_free_all(&buffer.arena)

        buffer.dirty = false
        if buffer.grammar == nil {
            return 0
        }

        context.allocator = vmem.arena_allocator(&buffer.arena)

        /*  Here is a funny story: I discovered why Tree Sitter is marginally justifiable
            I say "marginally" cause they're a Rust project nowadays??? They also force you to write JavaScript

            Anyways, you don't want to re-parse an entire text file every frame. That is outrageously expensive. 
            Even with `pegasus` which was supposed to be very optimized, this came as a big surprise!!!
            So for now I just keep a scrolling window (1000 lines) and only parse the text within there.
            believe me, it's either that or having typing characters take 5 business days
            until I solve the problem of incremental parsing myself someday....

            It's actually not too bad in practice
            unless you're editing programs where each function is over 1000 lines long.
            and believe me, I love massive and long functions, but I don't think ive ever gone over 1000 LoC for a single one
        */
        visible_buffer_text :: #force_inline proc(buffer: ^Buffer) -> string {
            cache_lines(buffer)
            text := buffer_text(buffer)
            count := len(buffer.lines)
            line := line_index(buffer, buffer.state.selection[0])

            first := clamp(line - PARSE_WINDOW_LINES / 2, 0, max(0, count - PARSE_WINDOW_LINES))
            last := min(first + PARSE_WINDOW_LINES, count)
            start := buffer.lines[first]
            end := len(text)
            if last < count {
                end = buffer.lines[last]
            }
            buffer.parse_offset = start
            buffer.parse_line_start = first
            buffer.parse_line_end = last // exclusive
            return text[start:end]
        }

        text := visible_buffer_text(buffer)

        reader: strings.Reader
        strings.reader_init(&reader, text)
        table := memo.new_table(512)
        matched, pos, captures, errors := peg.exec(&buffer.grammar.code, &reader, table)
        if !matched || pos != len(text) {
            return 0
        }
        // TODO: do something with the `errors`?

        buffer.captures = captures
        return 1 
    })

    define_syscall(kernel, "buffer_dirty", "", "bool", proc(kernel: ^Kernel, _: []u64) -> u64 {
        // scrolling window logic I described earlier
        buffer := active_buffer(kernel.editor)
        if buffer.dirty {
            return 1
        }
        line := line_index(buffer, buffer.state.selection[0])
        count := len(buffer.lines)

        if buffer.parse_line_start > 0 {
            if line < buffer.parse_line_start + PARSE_WINDOW_MARGIN {
                return 1
            }
        }
        if buffer.parse_line_end < count {
            if line >= buffer.parse_line_end - PARSE_WINDOW_MARGIN {
                return 1
            }
        }
        return 0 
    })

    /*  the next few syscalls are also for syntax highlighting
        this time, particularly, exposing the capture tree and assigning colors to source spans
    */
    define_syscall(kernel, "capture_root", "", "ptr", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        return u64(uintptr(buffer.captures))
    })

    define_syscall(kernel, "capture_start", "ptr", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        if capture == nil {
            return 0
        }
        return u64(active_buffer(kernel.editor).parse_offset + memo.capture_start(capture))
    })

    define_syscall(kernel, "capture_end", "ptr", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        if capture == nil {
            return 0
        }
        return u64(active_buffer(kernel.editor).parse_offset + memo.capture_end(capture))
    })

    define_syscall(kernel, "capture_is_node", "ptr", "bool", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        if capture == nil {
            return 0
        }
        return u64(capture.typ == .Node)
    })

    define_syscall(kernel, "capture_child_count", "ptr", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        if capture == nil {
            return 0
        }
        return u64(len(capture.children))
    })

    define_syscall(kernel, "capture_child", "ptr int", "ptr", proc(kernel: ^Kernel, args: []u64) -> u64 {
        index := int(args[0])
        capture := cast(^memo.Capture) uintptr(args[1])
        if capture == nil {
            return 0
        }
        if index < 0 || index >= len(capture.children) {
            return 0
        }
        return u64(uintptr(capture.children[index]))
    })

    span_bounds :: #force_inline proc(buffer: ^Buffer, font: rl.Font, start,end: int) -> rl.Rectangle {
        text := buffer_text(buffer)
        start,end := clamp(start, 0, len(text)), clamp(end, start, len(text))
        if start == end {
            return {}
        }

        pos := cursor_world_pos(buffer, font, start)
        min_x, min_y: f32
        max_x, max_y: f32
        found := false

        for codepoint in text[start:end] {
            if codepoint == '\n' {
                pos.x = 0 
                pos.y += FONT_SIZE
                continue
            }

            width := glyph_width(font, codepoint)
            if codepoint != ' ' && codepoint != '\t' && codepoint != '\r' {
                if !found {
                    min_x = pos.x
                    min_y = pos.y
                    max_x = pos.x + width
                    max_y = pos.y + FONT_SIZE
                    found = true
                } else {
                    min_x = min(min_x, pos.x)
                    min_y = min(min_y, pos.y)
                    max_x = max(max_x, pos.x + width)
                    max_y = max(max_y, pos.y + FONT_SIZE)
                }
            }
            pos.x += width
        }

        if !found {
            return {}
        }

        return rl.Rectangle { min_x, min_y, max_x - min_x, max_y - min_y}
    }

    define_syscall(kernel, "push_style_span", "int int int int", "", proc(kernel: ^Kernel, args: []u64) -> u64 {
        shader := Syntax_Shader_Id(args[0])
        rgba := args[1]
        end := int(args[2])
        start := int(args[3])

        buffer := active_buffer(kernel.editor)
        n := len(buffer_text(buffer))
        if start < 0 || end < start || end > n {
            return fault(kernel, "invalid style span")
        }
        if !(0 <= shader && shader < len(kernel.editor.syntax_shaders)) {
            return fault(kernel, "invalid syntax shader id - `%d`", shader)
        }

        color := rl.Color {
            u8((rgba >> 24) & 0xFF),
            u8((rgba >> 16) & 0xFF),
            u8((rgba >>  8) & 0xFF),
            u8( rgba        & 0xFF),
        }

        bounds: rl.Rectangle
        if shader != NO_GLSL_STYLE {
            bounds = span_bounds(buffer, kernel.editor.font, start, end)
        }
        append(&buffer.spans, Style_Span {
            start = start,
            end = end,
            color = color,
            shader = shader,
            bounds = bounds,
        })
        return 0
    })

    define_syscall(kernel, "capture_name_len", "ptr", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        grammar := active_buffer(kernel.editor).grammar
        if capture == nil || grammar == nil {
            return 0
        }
        if capture.typ != .Node {
            return 0
        }
        name := grammar.capture_names[int(capture.id)]
        return u64(len(name))
    })

    define_syscall(kernel, "capture_name_ptr", "ptr", "ptr", proc(kernel: ^Kernel, args: []u64) -> u64 {
        capture := cast(^memo.Capture) uintptr(args[0])
        grammar := active_buffer(kernel.editor).grammar
        if capture == nil || grammar == nil {
            return 0
        }
        if capture.typ != .Node {
            return 0
        }
        name := grammar.capture_names[int(capture.id)]
        return u64(uintptr(raw_data(name)))
    })

    /* This text editor has gotten wayyyyy out of hand */
    define_syscall(kernel, "compile_syntax_shader", "int ptr int ptr", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        frag_string := strings.trim_space(porth_string(args[0], args[1]))
        vert_string := strings.trim_space(porth_string(args[2], args[3]))
        vert := strings.clone_to_cstring(vert_string)
        frag := strings.clone_to_cstring(frag_string)
        defer {
            delete(vert)
            delete(frag)
        }

        shader := rl.LoadShaderFromMemory(vert_string != "" ? vert : nil, frag_string != "" ? frag : nil)
        if !rl.IsShaderValid(shader) || shader.id == rlgl.GetShaderIdDefault() {
            return fault(kernel, "invalid shader in `compile_syntax_shader`")
        }
        buffer := active_buffer(kernel.editor)

        syntax_shader: Syntax_Shader 
        syntax_shader.glsl = shader
        syntax_shader.time = rl.GetShaderLocation(shader, "time")
        syntax_shader.origin = rl.GetShaderLocation(shader, "origin")
        syntax_shader.size = rl.GetShaderLocation(shader, "size")
        syntax_shader.resolution = rl.GetShaderLocation(shader, "resolution")
        syntax_shader.camera_zoom = rl.GetShaderLocation(shader, "camera_zoom")
        syntax_shader.seed = rl.GetShaderLocation(shader, "seed")

        id := len(kernel.editor.syntax_shaders)
        append(&kernel.editor.syntax_shaders, syntax_shader)
        return u64(id)
    })

    /* the last syscalls just provide basic information and are quite short */
    define_syscall(kernel, "current_fps", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(rl.GetFPS())
    })

    define_syscall(kernel, "active_mode_name_len", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(len(kernel.editor.active_mode.name))
    })
    define_syscall(kernel, "active_mode_name_ptr", "", "ptr", proc(kernel: ^Kernel, _: []u64) -> u64 {
        name := kernel.editor.active_mode.name
        return u64(uintptr(raw_data(name)))
    })

    define_syscall(kernel, "cursor_line", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        return u64(line_index(buffer, buffer.state.selection[0]) + 1)
    })

    define_syscall(kernel, "cursor_column", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        text := buffer_text(buffer)
        pos := buffer.state.selection[0]
        start,_ := line_bounds(buffer, pos)
        col := u64(1)
        it := utf8.decode_grapheme_iterator_make(text[start:pos])
        for _,_ in utf8.decode_grapheme_iterate(&it) {
            col += 1
        }
        return col
    })

    define_syscall(kernel, "cursor_pos", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(active_buffer(kernel.editor).state.selection[0])
    })

    define_syscall(kernel, "selection_anchor", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(active_buffer(kernel.editor).state.selection[1])
    })

    define_syscall(kernel, "line_pos", "int", "int", proc(kernel: ^Kernel, args: []u64) -> u64 {
        buffer := active_buffer(kernel.editor)
        cache_lines(buffer)
        line := clamp(int(args[0]), 1, len(buffer.lines))
        return u64(buffer.lines[line - 1])
    })

    define_syscall(kernel, "buffer_name_len", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(len(active_buffer(kernel.editor).name))
    })
    define_syscall(kernel, "buffer_name_ptr", "", "ptr", proc(kernel: ^Kernel, _: []u64) -> u64 {
        name := active_buffer(kernel.editor).name
        return u64(uintptr(raw_data(name)))
    })

    define_syscall(kernel, "buffer_text_len", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(len(buffer_text(active_buffer(kernel.editor))))
    })
    define_syscall(kernel, "buffer_text_ptr", "", "ptr", proc(kernel: ^Kernel, _: []u64) -> u64 {
        text := buffer_text(active_buffer(kernel.editor))
        return u64(uintptr(raw_data(text)))
    })

    define_syscall(kernel, "path_to_plugin_len", "", "int", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(len(kernel.editor.path_to_plugin))        
    })
    define_syscall(kernel, "path_to_plugin_ptr", "", "ptr", proc(kernel: ^Kernel, _: []u64) -> u64 {
        return u64(uintptr(raw_data(kernel.editor.path_to_plugin)))
    })
}

define_syscall :: proc(kernel: ^Kernel, name: string, params: string, return_type: string, word: Native_Word) {
    /* infer `argc` from the `params` string */
    argc := 0
    rest := params
    for field in strings.fields_iterator(&rest) {
        switch field {
        // NOTE: will have to update this when I add `float` to Porth
        case "int","ptr","bool","addr":
            argc += 1
        case "ptr-to":
            assert(argc > 0, "ptr-to without a type")
        case: 
            assert(false, "invalid syscall param type")
        }
    }
    assert(argc <= 6, "too many syscall params")

    append(&kernel.syscalls, Syscall {
        name, params, argc, word, return_type
    })
}

// Odin's context logging system does alot of work for me...
fault :: proc(kernel: ^Kernel, msg: string, args: ..any, location := #caller_location) -> u64 {
    if !kernel.failed {
        log.errorf(msg, ..args, location=location)
    }
    kernel.failed = true
    return porth.SYS_ERROR
}

bind :: proc(kernel: ^Kernel, args: []u64, repeat: bool) -> u64 {
    word_name := porth_string(args[0], args[1])
    key_name := porth_string(args[2], args[3])
    mode_name := porth_string(args[4], args[5])

    mode := kernel.editor.modes[mode_name]
    if mode == nil {
        return fault(kernel, "unknown mode `%s`", mode_name)
    }

    parse_key :: #force_inline proc(name: string) -> (result: Keybind, ok: bool) {
        rest := name
        for {
            part,sep,tail := strings.partition(rest, "+")
            if part == "" {
                return Keybind{},false
            }
            if sep == "" {
                key,valid := parse_key_base(part)
                if !valid {
                    return Keybind{}, false
                }
                result.key = key
                return result, true
            }

            switch part {
            case "Ctrl":
                if result.ctrl {
                    return Keybind{}, false
                }
                result.ctrl = true

            case "Shift":
                if result.shift {
                    return Keybind{}, false
                }
                result.shift = true

            case:
                return Keybind{}, false
            }
            rest = tail
        }
    }

    parse_key_base :: #force_inline proc(name: string) -> (rl.KeyboardKey, bool) {
        if len(name) == 1 {
            c := name[0]
            if ('A' <= c && c <= 'Z') ||
               ('0' <= c && c <= '9') {
                return cast(rl.KeyboardKey) c, true
            }
        }

        switch name {
        case ",": return .COMMA, true
        case ".": return .PERIOD, true
        case ";": return .SEMICOLON, true
        case "'": return .APOSTROPHE, true
        case "/": return .SLASH, true
        case "-": return .MINUS, true
        case "=": return .EQUAL, true
        case "[": return .LEFT_BRACKET, true
        case "]": return .RIGHT_BRACKET, true

        case "Left":      return .LEFT, true
        case "Right":     return .RIGHT, true
        case "Up":        return .UP, true
        case "Down":      return .DOWN, true
        case "Home":      return .HOME, true
        case "End":       return .END, true
        case "Backspace": return .BACKSPACE, true
        case "Delete":    return .DELETE, true
        case "Enter":     return .ENTER, true
        case "Escape":    return .ESCAPE, true
        case "Space":     return .SPACE, true
        case "Tab":       return .TAB,   true
        }
        return .KEY_NULL, false
    }

    binding, valid := parse_key(key_name)
    if !valid {
        return fault(kernel, "unknown key `%s`", key_name)
    }

    word, found := kernel.dictionary[word_name]
    if !found || word == nil || !word.is_command {
        return fault(kernel, "invalid command `%s`", word_name)
    }
    // just override the keybind if it already exists
    binding.word = word
    binding.repeat = repeat
    for &existing in mode.bindings {
        if existing.key   == binding.key  &&
           existing.ctrl  == binding.ctrl &&
           existing.shift == binding.shift {
            existing = binding
            return 0
        }
    }

    append(&mode.bindings, binding)
    return 0
}

switch_buffer :: proc(editor: ^Editor, name: string) {
    /*  maybe it's not immediately obvious, but `switch_buffer` just switches the active buffer of the active split
        if the buffer doesn't exist, it creates it
    */
    get_or_create_buffer :: #force_inline proc(editor: ^Editor, name: string) -> ^Buffer {
        if buffer, ok := editor.buffers[name]; ok {
            return buffer
        }
        buffer := create_buffer(editor, name)
        return buffer
    }

    buffer := get_or_create_buffer(editor, name) 
    split := active_split(editor)
    if split.buffer == buffer {
        return
    }
    split.buffer = buffer
    split.camera.target = {}
}

create_buffer :: proc(editor: ^Editor, name: string) -> ^Buffer {
    if existing, ok := editor.buffers[name]; ok {
        return existing
    }

    // as seen in the inspiration for it all: https://pkg.odin-lang.org/examples/text_edit/
    buffer := new(Buffer)
    assert(vmem.arena_init_growing(&buffer.arena) == nil, "allocation fail, really?")
    buffer.builder = strings.builder_make()
    buffer.spans = make([dynamic]Style_Span)
    ed.init(&buffer.state, context.allocator, context.allocator)
    ed.setup_once(&buffer.state, &buffer.builder)
    buffer.state.translate_by_grapheme = true
    buffer.state.set_clipboard = proc(_: rawptr, text: string) -> bool {
        rl.SetClipboardText(strings.clone_to_cstring(text, context.temp_allocator))
        return true
    }
    buffer.state.get_clipboard = proc(_: rawptr) -> (string, bool) {
        cstr := rl.GetClipboardText()
        return string(cstr), cstr != nil
    }
    buffer.name = strings.clone(name)
    editor.buffers[buffer.name] = buffer
    buffer.dirty = true

    buffer.lines = make([dynamic]int)
    buffer.lines_dirty = true

    return buffer
}

destroy_buffer :: proc(buffer: ^Buffer) {
    ed.destroy(&buffer.state)
    strings.builder_destroy(&buffer.builder)
    delete(buffer.spans)
    delete(buffer.name)
    delete(buffer.lines)
    vmem.arena_destroy(&buffer.arena)
}

/*  EPISODE II.
    -----------
    Im telling you, vertical cursor movement is deceptively hard 
    because lines have different lengths... 
    so moving vertically means finding the position on the adjacent line
    and normal text editors have this behavior of saving the column across consective vertical cursor movements...
    and it's all very annoying
*/
editor_command :: proc(editor: ^Editor, cmd: ed.Command) {
    buffer := active_buffer(editor)
    text := buffer_text(buffer)
    state := &buffer.state

    // override Odin's text editor word commands to treat underscores and stuff as word boundaries
    word_right_pos :: #force_inline proc(text: string, pos: int) -> int {
        pos := clamp(pos, 0, len(text))
        it := utf8.decode_grapheme_iterator_make(text[pos:])
        first := true
        skipping_space := false
        initial_class: ed.Word_Class

        for _,g in utf8.decode_grapheme_iterate(&it) {
            class: ed.Word_Class

            for r in g.text {
                class = ed.word_class_ascii(r == '_' ? '.' : r)
                break
            }
            if first {
                first = false
                initial_class = class
                skipping_space = class == .Space
            }
            if skipping_space {
                if class != .Space {
                    return pos + g.byte_index
                }
                continue
            }
            if class != initial_class {
                if class == .Space {
                    skipping_space = true
                } else {
                    return pos + g.byte_index
                }
            }
        }
        return len(text)
    }

    word_left_pos :: #force_inline proc(text: string, pos: int) -> int {
        pos := clamp(pos, 0, len(text))
        first := true
        initial_class: ed.Word_Class

        for pos > 0 {
            r, size := utf8.decode_last_rune(text[:pos])
            class := ed.word_class_ascii(r == '_' ? '.' : r)
            if first {
                if class == .Space {
                    pos -= size
                    continue
                }
                first = false
                initial_class = class
            }
            if class != initial_class {
                break
            }
            pos -= size
        }
        return pos
    }

    #partial switch cmd {
    case .Word_Left, .Select_Word_Left, .Word_Right, .Select_Word_Right:
        pos := state.selection[0]
        if cmd == .Word_Left || cmd == .Select_Word_Left {
            pos = word_left_pos(text, pos)
        } else {
            pos = word_right_pos(text, pos)
        }
        state.selection[0] = pos
        if cmd == .Word_Left || cmd == .Word_Right {
            state.selection[1] = pos
        }
        state.moved_vertically = false
        return
    }

    // remember the cursor's horizontal position when moving up/down!
    cursor_x :: #force_inline proc(buffer: ^Buffer, font: rl.Font, pos: int) -> f32 {
        text := buffer_text(buffer)
        pos := clamp(pos, 0, len(text))
        line := line_index(buffer, pos)
        start := buffer.lines[line]
        return text_advance(font, text[start:pos])
    }

    if !state.moved_vertically {
        buffer.target_x = cursor_x(buffer, editor.font, buffer.state.selection[0])
    }

    // you gotta provide Odin text editor with the bounds of the current line
    pos := clamp(state.selection[0], 0, len(text))
    line := line_index(buffer, pos)
    start,end := line_bounds_at(buffer, line)
    state.line_start = start
    state.line_end = end
    state.up_index = pos
    state.down_index = pos

    // find the closest position to our cursor's x position (`target_x`) on ajacent lines
    cursor_on_line :: #force_inline proc(buffer: ^Buffer, font: rl.Font, start,end: int, target_x: f32) -> int {
        text := buffer_text(buffer)
        cursor := start
        x := f32(0) 
        best := abs(x - target_x)
        it := utf8.decode_grapheme_iterator_make(text[start:end])
        for _, grapheme in utf8.decode_grapheme_iterate(&it) {
            x += text_advance(font, grapheme.text)
            distance := abs(x - target_x)
            if distance < best {
                best = distance
                cursor = start + grapheme.byte_index + len(grapheme.text)
            }
        }
        return cursor
    }

    if line > 0 {
        prev_start,prev_end := line_bounds_at(buffer, line-1)
        state.up_index = cursor_on_line(buffer, editor.font, prev_start, prev_end, buffer.target_x)
    }
    if line+1 < len(buffer.lines) {
        next_start,next_end := line_bounds_at(buffer, line+1)
        state.down_index = cursor_on_line(buffer, editor.font, next_start, next_end, buffer.target_x)
    }
    ed.perform_command(state, cmd)

    #partial switch cmd {
    case .Backspace,.Delete,
         .Delete_Word_Left,.Delete_Word_Right,
         .New_Line,.Cut,.Paste,.Undo,.Redo:
        mark_buffer_dirty(buffer)
    }
}

/*  EPISODE III. (season finale)
    ----------------------------
    That's right, PMACS utilizes *BSP Technology* (Binary Space Partitioning)

    The problem is that: there are multiple windows into text buffers at once (the "Split"s)
    you want to be able to resize them by dragging on the edges
    but, each split shares space with the overall window
    so when you resize a split, how should the rest of the space get shared? 

    the answer is that you can just recurse thru the `splits` array thanks to the `children` indices
    so you can recalculate all of the areas from the "root" of the "tree" (the overall window)
*/
rebalance_splits :: proc(editor: ^Editor) {

    recalculate_area :: proc(editor: ^Editor, id: Split_Id, area: rl.Rectangle) {
        split := &editor.splits[id]
        split.area = area
        if is_leaf(split) {
            split.camera.offset = { area.x + area.width * 0.5, area.y + area.height * 0.5 }
            return
        }

        a,b := area,area
        if split.horizontal {
            a.height *= split.ratio
            b.y += a.height
            b.height -= a.height
        } else {
            a.width *= split.ratio
            b.x += a.width
            b.width -= a.width
        }

        recalculate_area(editor, split.children[0], a)
        recalculate_area(editor, split.children[1], b)
    }

    /*  And you heard the term "Binary Space Partitioning Tree" and thought it would be complicated!!!!
        you silly billy!!! you!!!!!!
    */
    recalculate_area(editor, 0, rl.Rectangle {
        0,0,f32(rl.GetScreenWidth()),f32(rl.GetScreenHeight())
    })
}

// use the golden ratio for objective beauty
split :: proc(editor: ^Editor, horizontal: bool, ratio := f32(0.618)) {
    id := editor.active_split
    old := editor.splits[id]
    first := len(editor.splits)

    new_split: Split
    new_split.buffer = old.buffer
    new_split.camera = old.camera

    append(&editor.splits, old)
    append(&editor.splits, new_split)
    editor.splits[id] = Split {
        children = { first, first+1 },
        horizontal = horizontal,
        ratio = clamp(ratio, 0.1, 0.9),
    }

    editor.active_split = first+1
    editor.drag_split = -1
    editor.resize_split = -1
    rebalance_splits(editor)
}

resize_split :: proc(editor: ^Editor) {
    split := &editor.splits[editor.resize_split]
    delta := rl.GetMouseDelta()
    r := split.area

    if split.horizontal {
        if r.height <= 0 {
            return
        }
        split.ratio += delta.y / r.height
    } else {
        if r.width <= 0 {
            return
        }
        split.ratio += delta.x / r.width
    }
    split.ratio = clamp(split.ratio, 0.1, 0.9)
    rebalance_splits(editor)
}

divider_at :: proc(editor: ^Editor, mouse: rl.Vector2) -> int {
    result := -1
    best := f32(RESIZE_MARGIN)

    for &split, i in editor.splits {
        if is_leaf(&split) {
            continue
        }
        area := split.area
        if !rl.CheckCollisionPointRec(mouse, area) {
            continue
        }

        distance: f32
        if split.horizontal {
            y := area.y + area.height * split.ratio
            distance = abs(mouse.y - y)
        } else {
            x := area.x + area.width * split.ratio
            distance = abs(mouse.x - x)
        }
        if distance < best {
            best = distance
            result = i
        }
    }
    return result
}

split_at :: proc(editor: ^Editor, mouse: rl.Vector2) -> int {
    for &split, i in editor.splits {
        if !is_leaf(&split) {
            continue
        }
        if rl.CheckCollisionPointRec(mouse, split.area) {
            return i
        }
    }
    return -1
}

switch_split :: proc(editor: ^Editor, id: Split_Id) -> bool {
    if id < 0 || id >= len(editor.splits) || !is_leaf(&editor.splits[id]){
        return false
    }
    editor.active_split = id
    editor.drag_split = -1
    return true
}

/*  `unsplit` is alot more arduous that I wish it was...
    but you gotta keep the `Split_Id`s stable
*/
unsplit :: proc(editor: ^Editor) {
    active := editor.active_split
    if editor.active_split == 0 {
        return
    }

    parent, sibling := -1,-1
    for split, i in editor.splits {
        if split.children[0] == active {
            parent,sibling = i,split.children[1]
            break
        }
        if split.children[1] == active {
            parent,sibling = i,split.children[0]
            break
        }
    }

    delete(editor.splits[active].modeline_text)
    editor.splits[parent] = editor.splits[sibling]
    remap :: #force_inline proc(i,a,b: int) -> int { 
        return i - (i > a ? 1 : 0) - (i > b ? 1 : 0) 
    }

    for i in 0..<len(editor.splits) {
        if i == active || i == sibling {
            continue
        }
        split := editor.splits[i]
        if !is_leaf(&split) {
            for &child in split.children {
                child = remap(child, active, sibling)
            }
        }
        editor.splits[remap(i,active,sibling)] = split
    }
    pop(&editor.splits)
    pop(&editor.splits)

    editor.active_split = remap(parent,active,sibling)
    for !is_leaf(active_split(editor)) {
        editor.active_split = active_split(editor).children[0]
    }
    editor.drag_split = -1
    editor.resize_split = -1
    rebalance_splits(editor)
}

/*  EPISODE IV. (season 2 start)
    ----------------------------
    this `main` function is insanely gnarly...
    although it appears chaotic, it's actually fairly structured trust...
*/
main :: proc() {
    /*  setup the debug tracking allocator
        you should think about how memory looks like and use arenas...
        but screw that crap I just want a text editor
        I'll just go and manually deal with the memory leaks like an Object Oriented Programmer expects the GC to
    */
    when ODIN_DEBUG {
        track: mem.Tracking_Allocator
        mem.tracking_allocator_init(&track, context.allocator)
        context.allocator = mem.tracking_allocator(&track)

        defer {
            if len(track.allocation_map) > 0 {
                fmt.eprintf("=== %v allocations not freed: ===\n", len(track.allocation_map))
                for _, entry in track.allocation_map {
                    fmt.eprintf("- %v bytes @ %v\n", entry.size, entry.location)
                }
            }

            if len(track.bad_free_array) > 0 {
                fmt.eprintf("=== %v incorrect frees: ===\n", len(track.bad_free_array))
                for entry in track.bad_free_array {
                    fmt.eprintf("- %p @ %v\n", entry.memory, entry.location)
                }
            }
            mem.tracking_allocator_destroy(&track)
        }
    }

    // use console logger for now, until we can actually start and have *messages*
    context.logger = log.create_console_logger(
        lowest = .Debug, opt = {
            .Level, .Short_File_Path, .Line, .Procedure, .Terminal_Color,
        }
    )
    defer log.destroy_console_logger(context.logger) 

    /* read the plugin */
    path_to_plugin,_ := os.get_executable_directory(context.allocator)
    module_path,_ := filepath.join({ path_to_plugin, "plugin/module.porth" })
    defer delete(module_path)
    
    data,err := os.read_entire_file(module_path, context.allocator)
    defer delete(data)
    if err != nil {
        fmt.println("\x1b[31mNO PLUGIN!!!!, `plugin/module.porth` MUST EXIST\x1b[0m")
        return
    }
    plugin := cast(string) data

    /* standard raylib dance */
    rl.SetConfigFlags({.WINDOW_RESIZABLE})
    rl.InitWindow(WINDOW_WIDTH, WINDOW_HEIGHT, "PMACS!")
    defer rl.CloseWindow()
    rl.SetTargetFPS(144)
    rl.SetExitKey(.KEY_NULL); 

    load_sdf_font :: #force_inline proc(path: cstring, base_size: i32, codepoints: []rune) -> rl.Font {
        file_size: i32
        data := rl.LoadFileData(path, &file_size)
        assert(data != nil)
        defer rl.UnloadFileData(data)

        font := rl.Font { baseSize = base_size, glyphPadding = 0 }
        font.glyphs = rl.LoadFontData(data, file_size, base_size, raw_data(codepoints), i32(len(codepoints)), .SDF, &font.glyphCount)
        assert(font.glyphs != nil)
        atlas := rl.GenImageFontAtlas(font.glyphs, &font.recs, font.glyphCount, base_size, 0, 1)
        defer rl.UnloadImage(atlas)
        font.texture = rl.LoadTextureFromImage(atlas)
        rl.SetTextureFilter(font.texture, .BILINEAR)
        return font
    }

    init_editor :: #force_inline proc(editor: ^Editor) {
        codepoints: [dynamic]rune
        defer delete(codepoints)
        // ascii, obviously
        for cp in 32..<127 {
            append(&codepoints, rune(cp))
        }
        for r in ADDITIONAL_CHARSET {
            append(&codepoints, r)
        }
    
        font_path,_ := filepath.join({ editor.path_to_plugin, FONT_PATH })
        font_path_cstring := strings.clone_to_cstring(font_path)
        defer {
            delete(font_path)
            delete(font_path_cstring)
        }
        editor.font = load_sdf_font(font_path_cstring, FONT_SIZE, codepoints[:])
        editor.text_shader = rl.LoadShaderFromMemory(nil, TEXT_SHADER)
        assert(rl.IsFontValid(editor.font), "font is hardcoded yet invalid wtf?")

        editor.buffers = make(map[string]^Buffer)
        editor.splits = make([dynamic]Split)
        editor.drag_split = -1
        editor.resize_split = -1
        editor.modes = make(map[string]^Mode)
        editor.grammars = make(map[string]^Grammar)
        editor.syntax_shaders = make([dynamic]Syntax_Shader)
        append(&editor.syntax_shaders, Syntax_Shader{}) // RESERVE `NO_GLSL_STYLE`
        define_kernel(editor, &editor.kernel)
        editor.words_that_run_every_frame = make([dynamic]^Word)

        create_buffer(editor, "*module*")
        create_buffer(editor, "*messages*")
        scratch := create_buffer(editor, "*scratch*")
        strings.write_string(&scratch.builder, SCRATCH_STARTING_TEXT)
        pos := len(SCRATCH_PREFIX)
        scratch.state.selection = {pos, pos}

        append(&editor.splits, Split { 
            buffer = scratch, 
            camera = rl.Camera2D { zoom = 1 },
        })
        editor.active_split = 0
        rebalance_splits(editor)
    }

    // believe me, this `nuke_editor` is just so that the tracking allocator doesn't yell at me
    nuke_editor :: #force_inline proc(editor: ^Editor) {
        for split in editor.splits {
            delete(split.modeline_text)
        }
        for _, buffer in editor.buffers {
            destroy_buffer(buffer)
            free(buffer)
        }
        for _,mode in editor.modes {
            delete(mode.bindings)
            delete(mode.name)
            free(mode)
        }
        delete(editor.buffers)
        delete(editor.splits)
        delete(editor.cached_config)
        delete(editor.modes)
        rl.UnloadFont(editor.font)
        if rl.IsShaderValid(editor.modeline_shader) {
            rl.UnloadShader(editor.modeline_shader)
        }
        if rl.IsShaderValid(editor.bg_shader) {
            rl.UnloadShader(editor.bg_shader)
        }

        for _,grammar in editor.grammars {
            vmem.arena_destroy(&grammar.arena)
            free(grammar)
        }
        delete(editor.grammars)

        for shader in editor.syntax_shaders[1:] {
            rl.UnloadShader(shader.glsl)
        }
        delete(editor.syntax_shaders)

        // unload the kernel
        delete(editor.kernel.dictionary)
        for module in editor.kernel.modules {
            destroy_module(module)
        }
        delete(editor.kernel.modules)
        delete(editor.kernel.pending_modules)
        delete(editor.kernel.syscalls)
        delete(editor.words_that_run_every_frame)
        delete(Registry)
    }

    init_config :: #force_inline proc(editor: ^Editor, source: string) -> bool {
        if editor.kernel.current_module != nil {
            fault(&editor.kernel, "cannot compile during invocation")
            return false
        }
        editor.kernel.failed = false

        module, ok := create_module(&editor.kernel, source)
        if !ok {
            fault(&editor.kernel, "module compilation failed")
            return false
        }
        export_module(module)

        config, found := editor.kernel.dictionary["configure"]
        if !found || config.module != module {
            fault(&editor.kernel, "missing `configure` procedure")
            return false
        }
        run_word(&editor.kernel, config)

        if editor.kernel.failed {
            return false
        }
        saved := strings.clone(source)
        delete(editor.cached_config)
        editor.cached_config = saved
        return true 
    }

    /* editor initialization and cleanup */
    editor: Editor 
    editor.path_to_plugin = path_to_plugin
    init_editor(&editor)
    defer nuke_editor(&editor)
    ok := init_config(&editor, plugin)
    if !ok {
        fmt.println("\x1b[31m`plugin/module.porth` otherwise failed to start...\x1b[0m")
        return
    }
    if editor.active_mode == nil {
        fmt.println("`plugin/module.porth` needs to set up at least 1 mode and `switch_mode` to it...")
        return
    }

    /*  I've probably done this enough times that you are wondering... 
        "why define all these nested `#force_inline` functions?"
        well that's because I hate this advice that every function should be microscopic and do one thing
        like, I write programs bro

        but sometimes I want to name a block of code and be able to jump out of it whenever I want
        Odin, unfortunately, is compsoy language and doesn't have `goto`
        so I have to setup a function declaration like cmon
        anyways, if I do this, chances are I only use these type of functions once
    */
    run_scratch :: #force_inline proc(editor: ^Editor) {
        scratch := editor.buffers["*scratch*"]
        kernel := &editor.kernel
        if kernel.current_module != nil {
            fault(kernel, "cannot compile here")
            return
        }
        kernel.failed = false

        b := strings.builder_make(context.temp_allocator)
        strings.write_string(&b, editor.cached_config)
        strings.write_string(&b, "\n")
        strings.write_string(&b, buffer_text(scratch))

        module, ok := create_module(kernel, strings.to_string(b)) 
        if !ok {
            fault(kernel, "scratch compilation failed")
            return
        }
        defer unload_module(module)

        // expose generated program in the reserved *module* buffer
        module_buffer := editor.buffers["*module*"]
        ed.clear_all(&module_buffer.state)
        strings.write_string(&module_buffer.builder, module.program)
        mark_buffer_dirty(module_buffer)

        word, found := module.words["scratch"]
        if !found {
            fault(kernel, "scratch proc not provided")
            return
        }
        run_word(kernel, word)
    }

    dispatch_keys :: #force_inline proc(editor: ^Editor) {
        ctrl := rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL)
        shift := rl.IsKeyDown(.LEFT_SHIFT) || rl.IsKeyDown(.RIGHT_SHIFT)

        for mode := editor.active_mode; mode != nil; mode = mode.parent {
            for binding in mode.bindings {
                pressed := rl.IsKeyPressed(binding.key) || 
                           (binding.repeat && rl.IsKeyPressedRepeat(binding.key))
                if !pressed || binding.ctrl != ctrl || binding.shift != shift {
                    continue
                }
                run_word(&editor.kernel, binding.word)
                return
            }
        }
    }

    resize_when_dragging_split :: #force_inline proc(editor: ^Editor) -> bool {
        divider := editor.resize_split
        if divider < 0 {
            divider = divider_at(editor, rl.GetMousePosition())
        }

        if divider >= 0 {
            split := &editor.splits[divider]
            rl.SetMouseCursor(split.horizontal ? .RESIZE_NS : .RESIZE_EW)
        } else {
            rl.SetMouseCursor(.DEFAULT)
        }

        if editor.resize_split >= 0 {
            if rl.IsMouseButtonDown(.LEFT) {
                resize_split(editor)
            } else {
                editor.resize_split = -1
            }
            return true
        }

        if divider >= 0 && rl.IsMouseButtonPressed(.LEFT) {
            editor.resize_split = divider
            editor.drag_split = -1
            return true
        }
        return false
    }

    cursor_at :: #force_inline proc(buffer: ^Buffer, font: rl.Font, mouse_x,mouse_y: f32) -> int {
        text := buffer_text(buffer)
        line := max(0, int(mouse_y / FONT_SIZE))
        start,end := line_bounds_at(buffer, line)

        // find the cell the cursor is on
        x: f32
        it := utf8.decode_grapheme_iterator_make(text[start:end])
        for _,grapheme in utf8.decode_grapheme_iterate(&it) {
            width := text_advance(font, grapheme.text)
            if mouse_x < x + width {
                return start + grapheme.byte_index
            }
            x += width
        }
        return end 
    }

    input :: #force_inline proc(editor: ^Editor) {
        for _,buffer in editor.buffers {
            ed.update_time(&buffer.state)
        }

        // text input
        was_inserting := editor.active_mode.insert_text
        dispatch_keys(editor)
        split := active_split(editor)
        buffer := split.buffer
        insert_text := was_inserting && editor.active_mode.insert_text
        for r := rl.GetCharPressed(); r != 0; r = rl.GetCharPressed() {
            if insert_text {
                ed.input_rune(&buffer.state, r)
                mark_buffer_dirty(buffer)
            }
        }
        text := buffer_text(active_buffer(editor))
        mouse := rl.GetMousePosition()
        ctrl := rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL)

        // split resize
        if resize_when_dragging_split(editor) {
            return
        }

        if rl.IsMouseButtonPressed(.LEFT) {
            index := split_at(editor, mouse)
            if index >= 0 {
                switch_split(editor, index)
                editor.drag_split = index
                split := active_split(editor)
                buffer := split.buffer

                // begin cursor anchor when panning camera 
                if ctrl {
                    pos := cursor_world_pos(buffer, editor.font, buffer.state.selection[0])
                    pos.y += FONT_SIZE * 0.5
                    editor.pan_anchor = rl.GetWorldToScreen2D(pos, split.camera)
                } else {
                    // select text normally
                    world := rl.GetScreenToWorld2D(mouse, split.camera)
                    cursor := cursor_at(buffer, editor.font, world.x, world.y)
                    buffer.state.selection = { cursor, cursor }
                    buffer.state.moved_vertically = false
                }
            }
        }

        if rl.IsMouseButtonDown(.LEFT) && editor.drag_split >= 0 {
            split := &editor.splits[editor.drag_split]
            if ctrl {
                split.camera.target -= rl.GetMouseDelta() / split.camera.zoom

                // cursor stays in place when camera is panning
                buffer := split.buffer
                world := rl.GetScreenToWorld2D(editor.pan_anchor, split.camera)
                cursor := cursor_at(buffer, editor.font, world.x, world.y)
                buffer.state.selection = { cursor, cursor }
                buffer.state.moved_vertically = false
            } else {
                // drag and select text normally
                buffer := split.buffer
                world := rl.GetScreenToWorld2D(mouse, split.camera)
                cursor := cursor_at(buffer, editor.font, world.x, world.y)
                buffer.state.selection[0] = cursor
                buffer.state.moved_vertically = false
            }
        }
        if rl.IsMouseButtonReleased(.LEFT) {
            editor.drag_split = -1
        }

        wheel := rl.GetMouseWheelMove()
        if wheel != 0 {
            index := split_at(editor, mouse)
            if index >= 0 {
                // scroll modeline
                split := &editor.splits[index]
                if mouse.y >= split.area.y + split.area.height - MODELINE_HEIGHT {
                    split.modeline_offset -= wheel * 40
                    return
                }

                // camera zoom
                if ctrl {
                    if index >= 0 {
                        split.camera.zoom = clamp(split.camera.zoom + wheel * 0.1, 0.25, 4.0)
                    }
                    return
                }
            }

            // scroll cursor
            if !ctrl {
                cmd := wheel > 0 ? ed.Command.Up : ed.Command.Down
                for _ in 0..<max(1, int(abs(wheel))) {
                    editor_command(editor, cmd)
                }
            }
        }
    }

    // NOW we switch the logger for good
    context.logger = log.Logger {
        procedure = messages_logger,
        data = &editor,
        lowest_level = .Debug,
    }

    for !rl.WindowShouldClose() {
        defer free_all(context.temp_allocator)
        if rl.IsWindowResized() {
            rebalance_splits(&editor)
        }
        /* HANDLE INPUT */
        input(&editor)
        /* RUN PENDING MODULES */
        if len(editor.kernel.pending_modules) > 0 {
            module := editor.kernel.pending_modules[len(editor.kernel.pending_modules)-1]
            pop(&editor.kernel.pending_modules)
            run_word(&editor.kernel, module.words["__temp_module"])
            unload_module(module)
        }

        /* RUN ENTIRE SCRATCH BUFFER CONTENTS FROM MAGICAL `F5` KEY IF WE ARE ON SCRATCH BUFFER */
        if rl.IsKeyPressed(.F5) && active_buffer(&editor).name == "*scratch*" {
            // clear messages
            messages := editor.buffers["*messages*"]
            ed.clear_all(&messages.state)
            mark_buffer_dirty(messages)

            // switch to messages automatically
            switch_buffer(&editor, "*messages*")
            run_scratch(&editor)
            if default_message, exists := editor.kernel.dictionary["default_message"]; exists {
                run_word(&editor.kernel, default_message)
            }
        }

        /* HOOKS */
        for word in editor.words_that_run_every_frame {
            run_word(&editor.kernel, word)
        }
        
        /* CAMERA CONTROLS */
        if !(rl.IsKeyDown(.LEFT_CONTROL) || rl.IsKeyDown(.RIGHT_CONTROL)) {
            split := active_split(&editor)
            cursor_pos := cursor_world_pos(split.buffer, editor.font, split.buffer.state.selection[0])
            cursor_pos.y += FONT_SIZE * 0.5 // track center
            screen := rl.GetWorldToScreen2D(cursor_pos, split.camera)

            dx := screen.x - split.camera.offset.x
            dy := screen.y - split.camera.offset.y
            limit_x := split.area.width * DEADZONE_X
            limit_y := split.area.height * DEADZONE_Y
            desired := split.camera.target
            desired.x += (dx - clamp(dx, -limit_x, limit_x)) / split.camera.zoom
            desired.y += (dy - clamp(dy, -limit_y, limit_y)) / split.camera.zoom
            t := f32(1) - math.exp(-f32(CAMERA_SPEED) * rl.GetFrameTime())
            split.camera.target += (desired - split.camera.target) * t
        }

        // and this is it!!!
        rl.BeginDrawing()
        defer rl.EndDrawing()
        rl.ClearBackground(BG_COLOR)
        for &split in editor.splits {
            if !is_leaf(&split) {
                continue
            }
            draw_split(&editor, &split)
        }
    }

} /* END OF `main` */

/*  EPISODE V.
    ----------
    reserved messages buffer
*/
message :: proc(editor: ^Editor, text: string) {
    buffer := editor.buffers["*messages*"]
    if buffer == nil {
        return
    }
    strings.write_string(&buffer.builder, text)
    mark_buffer_dirty(buffer)
}

messages_logger :: proc(data: rawptr, level: log.Level, text: string, options: log.Options, loc := #caller_location) {
    editor := cast(^Editor)data
    msg := fmt.tprintf("[%v] %v:%d: %s\n", level, loc.file_path, loc.line, text)
    message(editor, msg)
}

/*  EPISODE VI.
    -----------
    rendering, everything is in `draw_split`
*/
draw_split :: proc(editor: ^Editor, split: ^Split) {
    area := split.area
    rl.BeginScissorMode(i32(area.x), i32(area.y), i32(area.width), i32(area.height))
    defer rl.EndScissorMode()

    draw_background :: #force_inline proc(editor: ^Editor, split: ^Split) {
        shader := editor.bg_shader
        if !rl.IsShaderValid(shader) {
            return
        }

        area := split.area
        time := f32(rl.GetTime())
        resolution := rl.Vector2 { area.width, area.height }
        origin := rl.Vector2 { area.x, f32(rl.GetScreenHeight()) - area.y - area.height }

        camera_target := split.camera.target
        camera_zoom := split.camera.zoom

        buffer := split.buffer
        cursor := cursor_world_pos(buffer, editor.font, buffer.state.selection[0])

        is_active: i32 = split == active_split(editor) ? 1 : 0

        rl.SetShaderValue(shader, editor.bg_shader_time_loc, &time, .FLOAT)
        rl.SetShaderValue(shader, editor.bg_shader_res_loc, &resolution, .VEC2)
        rl.SetShaderValue(shader, editor.bg_shader_origin_loc, &origin, .VEC2)
        rl.SetShaderValue(shader, editor.bg_shader_cam_target_loc, &camera_target, .VEC2)
        rl.SetShaderValue(shader, editor.bg_shader_cam_zoom_loc, &camera_zoom, .FLOAT)
        rl.SetShaderValue(shader, editor.bg_shader_cursor_loc, &cursor, .VEC2)
        rl.SetShaderValue(shader, editor.bg_shader_active_loc, &is_active, .INT)

        rl.BeginShaderMode(shader)
        rl.DrawRectangleRec(area, rl.WHITE)
        rl.EndShaderMode()
    }

    shade_text :: #force_inline proc(editor: ^Editor, split: ^Split) {
        buffer := split.buffer
        time := f32(rl.GetTime())
        camera_zoom := split.camera.zoom
        resolution := rl.Vector2 { f32(rl.GetScreenWidth()), f32(rl.GetScreenHeight()) }
        
        visible := visible_world_rect(split)
        padding :: f32(100)

        for span in buffer.spans {
            if span.shader == NO_GLSL_STYLE {
                continue
            }
            rect := span.bounds 
            if rect.width <= 0 || rect.height <= 0 {
                continue
            }
            padded := rl.Rectangle {
                rect.x - padding, rect.y - padding, rect.width + padding * 2, rect.height + padding * 2
            }
            if !rl.CheckCollisionRecs(padded, visible) {
                continue
            }

            seed := f32(span.start % 65521)
            shader := &editor.syntax_shaders[span.shader]

            top_left := rl.GetWorldToScreen2D({ rect.x, rect.y }, split.camera)
            bottom_right := rl.GetWorldToScreen2D({ rect.x + rect.width, rect.y + rect.height }, split.camera)
            screen_rect := rl.Rectangle { top_left.x, top_left.y, bottom_right.x - top_left.x, bottom_right.y - top_left.y }
            origin := rl.Vector2 { screen_rect.x, resolution.y - screen_rect.y - screen_rect.height }
            size := rl.Vector2 { screen_rect.width, screen_rect.height }

            rl.BeginShaderMode(shader.glsl)

            rl.SetShaderValue(shader.glsl, shader.time, &time, .FLOAT)
            rl.SetShaderValue(shader.glsl, shader.origin, &origin, .VEC2)
            rl.SetShaderValue(shader.glsl, shader.size, &size, .VEC2)
            rl.SetShaderValue(shader.glsl, shader.resolution, &resolution, .VEC2)
            rl.SetShaderValue(shader.glsl, shader.camera_zoom, &camera_zoom, .FLOAT)
            rl.SetShaderValue(shader.glsl, shader.seed, &seed, .FLOAT)
            rl.DrawRectangleRec(padded, rl.WHITE)

            rl.EndShaderMode()
        }
    }

    draw_cursor :: #force_inline proc(x,y,width: f32, blink: bool) {
        if int(rl.GetTime() / CURSOR_BLINK_RATE) % 2 == 0 || !blink {
            rect := rl.Rectangle { x, y, width, FONT_SIZE }
            rl.DrawRectangleRec(rect, SELECT_COLOR)
        }
    }

    build_colors :: #force_inline proc(buffer: ^Buffer, start,end: int, allocator := context.temp_allocator) -> []rl.Color {
        colors := make([]rl.Color, end - start, allocator)
        for &color in colors {
            color = rl.RAYWHITE
        }
        for span in buffer.spans {
            if span.end <= start || span.start >= end {
                continue
            }
            lo := max(span.start, start)
            hi := min(span.end, end)
            for i in lo..<hi {
                colors[i - start] = span.color
            }
        }
        return colors
    }

    // draws the buffer from the split, that's why `draw_buffer` is inside `draw_split`
    draw_buffer :: #force_inline proc(editor: ^Editor, split: ^Split) {
        buffer := split.buffer
        scale := cast(f32) FONT_SIZE / cast(f32) editor.font.baseSize
        line_height := cast(f32) FONT_SIZE
        lo,hi := ed.sorted_selection(&buffer.state)
        cursor_pos := buffer.state.selection[0]
        text := buffer_text(buffer)
        cell_width := glyph_width(editor.font, ' ')
        space_width := glyph_width(editor.font, ' ')

        cache_lines(buffer)
        visible := visible_world_rect(split)
        first_line := clamp(int(math.floor(visible.y / FONT_SIZE)), 0, len(buffer.lines))
        last_line := clamp(int(math.ceil((visible.y + visible.height) / FONT_SIZE)), 0, len(buffer.lines))

        if first_line >= last_line {
            return
        }
        visible_start,_ := line_bounds_at(buffer, first_line)
        _,visible_end := line_bounds_at(buffer, last_line - 1)
        colors := build_colors(buffer, visible_start, visible_end)

        for line in first_line..<last_line {
            start,end := line_bounds_at(buffer, line)
            render_cursor := rl.Vector2 { 0, f32(line) * FONT_SIZE }

            // line numbers
            prefix := fmt.tprintf("%d |", line + 1)
            number_cursor := rl.Vector2 { -text_advance(editor.font, prefix), render_cursor.y }
            for codepoint in prefix {
                rl.DrawTextCodepoint(editor.font, codepoint, number_cursor, FONT_SIZE, rl.GRAY)
                number_cursor.x += glyph_width(editor.font, codepoint)
            }

            // draw the line 
            for codepoint,offset in text[start:end] {
                i := start + offset
                cell_width := glyph_width(editor.font, codepoint)
                if i >= lo && i < hi {
                    rl.DrawRectangleRec(
                        rl.Rectangle { render_cursor.x, render_cursor.y, cell_width, line_height }, 
                        SELECT_COLOR
                    )
                }
                if i == cursor_pos {
                    draw_cursor(render_cursor.x, render_cursor.y, cell_width, editor.cursor_blink)
                }
                rl.DrawTextCodepoint(editor.font, codepoint, render_cursor, FONT_SIZE, colors[i - visible_start])
                render_cursor.x += cell_width
            }

            // cursor on newline or EOF
            if end < len(text) && end >= lo && end < hi {
                rl.DrawRectangleRec(
                    rl.Rectangle { render_cursor.x, render_cursor.y, space_width, line_height },
                    SELECT_COLOR,
                )
            }
            if cursor_pos == end {
                draw_cursor(render_cursor.x, render_cursor.y, space_width, editor.cursor_blink)
            }
        }
    }

    draw_modeline :: #force_inline proc(editor: ^Editor, split: ^Split, text: string) {
        area := split.area
        h: i32 = MODELINE_HEIGHT
        x := i32(area.x)
        y := i32(area.y + area.height) - h
        w := i32(area.width)
        resolution := rl.Vector2 { f32(w), f32(h) }
        origin := rl.Vector2 { f32(x), f32(rl.GetScreenHeight() - y - h) }

        buffer := split.buffer
        time := f32(rl.GetTime())
        is_active: i32 = split == active_split(editor) ? 1 : 0

        shader := editor.modeline_shader 
        if rl.IsShaderValid(shader) {
            rl.SetShaderValue(editor.modeline_shader, editor.modeline_shader_time_loc, &time, .FLOAT)
            rl.SetShaderValue(editor.modeline_shader, editor.modeline_shader_res_loc, &resolution, .VEC2)
            rl.SetShaderValue(editor.modeline_shader, editor.modeline_shader_origin_loc, &origin, .VEC2)
            rl.SetShaderValue(editor.modeline_shader, editor.modeline_shader_active_loc, &is_active, .INT)

            rl.BeginShaderMode(editor.modeline_shader)
            rl.DrawRectangle(x, y, w, h, rl.WHITE)
            rl.EndShaderMode()
        } else {
            rl.DrawRectangle(x, y, w, h, rl.WHITE)
        }

        cstr := strings.clone_to_cstring(text, context.temp_allocator)
        size := rl.MeasureTextEx(editor.font, cstr, MODELINE_FONT_SIZE, 1)
        max_offset := max(0, size.x - f32(w) + FONT_SPACING * 2)
        split.modeline_offset = clamp(split.modeline_offset, 0, max_offset)

        rl.DrawTextEx(
            editor.font, 
            cstr,
            rl.Vector2 { 
                f32(x) + FONT_SPACING - split.modeline_offset,
                f32(y) + (f32(h) - MODELINE_FONT_SIZE) * 0.5, 
            },
            MODELINE_FONT_SIZE, 1, 
            rl.BLACK
        )
    }

    /* is this what they call a "pipeline"??? */
    draw_background(editor, split)
    rl.BeginMode2D(split.camera)
    shade_text(editor, split)
    rl.BeginShaderMode(editor.text_shader)
    draw_buffer(editor, split)
    rl.EndShaderMode()
    rl.EndMode2D()
    draw_modeline(editor, split, split.modeline_text)
}

/* EPISODE VII.
   ------------
   This is the dirty work behind the scenes that power the kernel
   in particular, `generate_syscalls` which actually binds our syscalls to Porth procedures so they can be used
   it's like a bindings generator
*/
generate_syscalls :: proc(kernel: ^Kernel, b: ^strings.Builder) {
    for syscall, i in kernel.syscalls {
        if syscall.return_type == "" {
            fmt.sbprintf(b, "proc %s %s in %d syscall%d drop end\n",
                syscall.name, syscall.params, AUTO_GENERATED_SYSCALL_BASE+i, syscall.argc
            )
        } else {
            fmt.sbprintf(b, "proc %s %s -- %s in %d syscall%d cast(%s) end\n",
                syscall.name, syscall.params, syscall.return_type, 
                AUTO_GENERATED_SYSCALL_BASE+i, syscall.argc, syscall.return_type
            )
        }
    }
    for entry in EDITOR_COMMANDS {
        fmt.sbprintf(b, "proc %s in %d __editor_command end\n", entry.name, int(entry.command))
    }
}

/*  `create_module` is actually quite important
    because it does the "pipeline" to setup Porth
    in hindsight maybe "Porth_Process" was a better name than "Module"? 
    mayb im overthinking it. Shoulda named it "Bikeshedder"
*/
create_module :: proc(kernel: ^Kernel, source: string) -> (^Module, bool) {
    module := new(Module)
    module.kernel = kernel

    _= vmem.arena_init_growing(&module.arena)
    module.allocator = vmem.arena_allocator(&module.arena)
    success := false
    defer if !success {
        vmem.arena_destroy(&module.arena)
        free(module)
    }

    module.words = make(map[string]^Word, allocator = module.allocator)

    b := strings.builder_make(module.allocator)
    generate_syscalls(kernel, &b)
    strings.write_string(&b, "\n")
    strings.write_string(&b, source)
    fmt.sbprintf(&b, PORTH_MODULE_ENTRY, DISPATCH)
    module.program = cast(string) normalize_crlf_in_place(transmute([]u8) strings.to_string(b))

    std_path,_ := filepath.join({ kernel.editor.path_to_plugin, "porth/std" })
    plugin_path,_ := filepath.join({ kernel.editor.path_to_plugin, "plugin/" })
    defer {
        delete(std_path)
        delete(plugin_path)
    }

    ch: porth.Checker
    porth.init_compiler(&ch, module.allocator)
    ch.include_paths = []string { ".", std_path, plugin_path }
    // gotta init the lexer manually... I could have a `porth.lex_string` but it's not that bad....
    lexer: porth.Lexer
    porth.init_lexer(&lexer, "*module*", module.program, module.allocator)
    porth.lex(module.program, &lexer)
    if !porth.compile_tokens_into_ops(&ch, lexer.tokens[:]) {
        return nil, false
    }
    porth.link(&ch)
    if !porth.type_check_program(&ch) {
        return nil, false
    }

    porth.init_x86_generator(&module.gen, module.allocator)
    porth.lower_program_to_x86(&module.gen, &ch)
    porth.make_x86_exe(&module.gen)
    jit := &module.gen.jit
    jit.syscall = syscall_handler
    jit.odin_ctx = context
    // `puts` and `print` will remain printing to stdout
    jit.print = proc "sysv" (jit: ^porth.x86_Jit, value: u64) {
        context = jit.odin_ctx
        fmt.println(transmute(i64) value)
    }

    Registry[jit] = module
    for procc, i in ch.procs {
        if procc.name == "main" || procc.name == "__pmacs_command" {
            continue
        }

        word := new(Word, module.allocator)
        word.module = module
        word.proc_id = u64(i)
        word.is_command = procc.ins.count == 0 && procc.outs.count == 0
        module.words[procc.name] = word
    }
    append(&kernel.modules, module)
    success = true
    return module, success
}

destroy_module :: proc(module: ^Module) {
    delete_key(&Registry, &module.gen.jit)
    porth.nuke_x86_exe(&module.gen.jit)
    vmem.arena_destroy(&module.arena)
    free(module)
}

unload_module :: proc(module: ^Module) {
    kernel := module.kernel
    for name, word in module.words {
        exported, ok := kernel.dictionary[name]
        if ok && exported == word {
            delete_key(&kernel.dictionary, name)
        }
    }
    for m, i in kernel.modules {
        if m == module {
            kernel.modules[i] = kernel.modules[len(kernel.modules) - 1]
            pop(&kernel.modules)
            break
        }
    }
    destroy_module(module)
}

export_module :: proc(module: ^Module) {
    for name, word in module.words {
        module.kernel.dictionary[name] = word
    }
}

// NOTE: not used currently, just here as a note
export_word :: proc(module: ^Module, name: string) -> bool {
    word, ok := module.words[name]
    if !ok {
        return false
    }
    module.kernel.dictionary[name] = word
    return true
}

run_word :: proc(kernel: ^Kernel, word: ^Word) {
    if word == nil {
        fault(kernel, "nil word")
        return
    }
    if !word.is_command {
        fault(kernel, "word is not command")
        return
    }

    module := word.module
    jit := &module.gen.jit
    if module.running || kernel.current_module != nil {
        fault(kernel, "recursive invocation")
        return
    }
    if word.proc_id >= u64(len(jit.proc_addrs)) {
        fault(kernel, "invalid procedure ID")
        return
    }
    kernel.failed = false
    kernel.current_module = module
    module.running = true
    module.pending_proc = word.proc_id
    defer {
        module.running = false
        kernel.current_module = nil
    }
    jit.odin_ctx = context
    porth.fiat_executio(jit)
}

syscall_handler :: proc "sysv" (jit: ^porth.x86_Jit, number: u64, args: [^]u64, count: u64) -> u64 {
    context = jit.odin_ctx
    module, ok := Registry[jit]
    if !ok {
        return porth.SYS_ERROR
    }
    kernel := module.kernel
    if kernel.failed { 
        return porth.SYS_ERROR
    }

    if porth.Syscall(number) == .EXIT {
        return porth.SYS_ERROR
    }
    // inherit the Porth standard library runtime
    if 1 <= number && number < len(porth.Syscall) {
        return porth.basic_syscall_handler(jit,number,args,count)
    }

    // PMACS Porth runtime extension
    if number == DISPATCH {
        if count != 0 {
            return porth.SYS_ERROR
        }
        return module.pending_proc
    }
    // AS well as the generated syscalls
    if number >= AUTO_GENERATED_SYSCALL_BASE {
        index := number - AUTO_GENERATED_SYSCALL_BASE
        if index < u64(len(kernel.syscalls)) {
            entry := &kernel.syscalls[int(index)]
            if count == u64(entry.argc) {
                return entry.word(kernel, args[:int(count)])
            }
        }
    }

    return fault(kernel, "unknown syscall `%d`", number)
}

/* EPISODE VIII. (season finale)
   -----------------------------
   annoying helpers that are, unfortunately, used *alot* (or at least should be)
*/
active_split  :: proc(e:^Editor) -> ^Split { return &e.splits[e.active_split] }
active_buffer :: proc(e:^Editor) -> ^Buffer { return active_split(e).buffer }
buffer_text   :: proc(b:^Buffer) -> string { return strings.to_string(b.builder) }

porth_string :: proc(ptr, length: u64) -> string {
    if length == 0 do return ""
    data := cast([^]u8) uintptr(ptr)
    return string(data[:int(length)])
}

is_leaf :: proc(split: ^Split) -> bool {
    return split.children[0] == 0
}

/*  These `line_` related procedures are actually quite importante because of the caching for perf
    which allows for culling in `draw_buffer`
*/
line_bounds :: proc(buffer: ^Buffer, pos: int) -> (int, int) { 
    return line_bounds_at(buffer, line_index(buffer, pos)) 
}

cache_lines :: proc(buffer: ^Buffer) {
    if !buffer.lines_dirty {
        return
    }
    clear(&buffer.lines)
    append(&buffer.lines, 0)
    text := buffer_text(buffer)
    for i in 0..<len(text) {
        if text[i] == '\n' {
            append(&buffer.lines, i+1)
        }
    }
    buffer.lines_dirty = false
}

line_bounds_at :: proc(buffer: ^Buffer, line: int) -> (int, int) {
    cache_lines(buffer)
    line := clamp(line, 0, len(buffer.lines) - 1)
    start := buffer.lines[line]
    end := len(buffer_text(buffer))
    if line + 1 < len(buffer.lines) {
        end = buffer.lines[line+1] - 1
    }
    return start, end
}

line_index :: proc(buffer: ^Buffer, pos: int) -> int {
    cache_lines(buffer)
    pos := clamp(pos, 0, len(buffer_text(buffer)))
    lo,hi := 0,len(buffer.lines)
    for lo < hi {
        mid := lo + (hi - lo) / 2
        if buffer.lines[mid] <= pos {
            lo = mid+1
        } else {
            hi = mid
        }
    }
    return lo - 1
}

cursor_world_pos :: proc(buffer: ^Buffer, font: rl.Font, pos: int) -> rl.Vector2 {
    text := buffer_text(buffer)
    pos := clamp(pos, 0, len(text))
    line := line_index(buffer, pos)
    start := buffer.lines[line]
    return rl.Vector2 { text_advance(font, text[start:pos]), f32(line) * FONT_SIZE }
}

text_advance :: proc(font: rl.Font, text: string) -> f32 {
    width: f32
    for codepoint in text {
        if codepoint == '\n' do break
        width += glyph_width(font, codepoint)
    }
    return width
}

glyph_width :: proc(font: rl.Font, codepoint: rune) -> f32 {
    index := rl.GetGlyphIndex(font, codepoint)
    glyph := font.glyphs[index]
    rect := font.recs[index]
    advance := cast(f32) glyph.advanceX
    if advance == 0 {
        advance = rect.width + cast(f32) glyph.offsetX
    }
    scale := cast(f32) FONT_SIZE / cast(f32) font.baseSize
    return advance * scale + FONT_SPACING
}

normalize_crlf_in_place :: proc(data: []u8) -> []u8 {
    write_index := 0
    for read_index := 0; read_index < len(data); read_index += 1 {
        if data[read_index] == '\r' {
            if read_index + 1 < len(data) && data[read_index + 1] == '\n' {
                continue
            }
            data[write_index] = '\n'
        } else {
            data[write_index] = data[read_index]
        }
        write_index += 1
    }
    return data[:write_index]
}

visible_world_rect :: proc(split: ^Split) -> rl.Rectangle {
    top_left := rl.GetScreenToWorld2D({ split.area.x, split.area.y }, split.camera)
    bottom_right := rl.GetScreenToWorld2D(
        { split.area.x + split.area.width, split.area.y + split.area.height }, 
        split.camera
    )
    return rl.Rectangle {
        top_left.x, top_left.y, bottom_right.x - top_left.x, bottom_right.y - top_left.y
    }
}

mark_buffer_dirty :: proc(buffer: ^Buffer) {
    buffer.dirty = true
    buffer.lines_dirty = true
}

word_end_range :: proc(text: string, pos: int) -> (int, int) {
    pos := clamp(pos, 0, len(text))
    start, finish := pos, pos

    it := utf8.decode_grapheme_iterator_make(text[pos:])
    first := true
    found := false
    target_class: ed.Word_Class
    for _,g in utf8.decode_grapheme_iterate(&it) {
        offset := pos + g.byte_index
        class: ed.Word_Class
        for r in g.text {
            class = ed.word_class_ascii(r == '_' ? '.' : r)
            break
        }

        // start search after the current char
        if first {
            first = false
            if class != .Space {
                start = offset
                finish = offset + len(g.text)
            }
            continue
        }

        if !found {
            if class == .Space {
                continue
            }
            target_class = class
            found = true
        }

        if class != target_class {
            break
        }
        start = offset
        finish = offset + len(g.text)
    }
    
    return start, finish
}
