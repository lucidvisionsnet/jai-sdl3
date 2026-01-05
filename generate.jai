#run build();

vulkan_support := false;

build :: () {
  set_build_options_dc(.{do_output=false});

  options := get_build_options();
  args := options.compile_time_command_line;
  vulkan_support = array_find(args, "-vulkan");

  if !generate_bindings_sdl3() {
    compiler_set_workspace_status(.FAILED);
    return;
  }

  if !generate_bindings_sdl3_image() {
    compiler_set_workspace_status(.FAILED);
    return;
  }

  if !generate_bindings_sdl3_ttf() {
    compiler_set_workspace_status(.FAILED);
    return;
  }
}

generate_bindings_sdl3 :: () -> bool {

  output_filename: string;
  opts: Generate_Bindings_Options;

  {
    #if OS == .WINDOWS {
      output_filename = "windows/windows.jai";
      opts.strip_flags = .FUNCTIONS_WITH_VALIST;

      FOOTER :: #string EOF
#if CPU == .X64 {
    sdl3 :: #library,no_dll "bin/x64/SDL3";
} else #if CPU == .ARM64 {
    sdl3 :: #library,no_dll "bin/arm64/SDL3";
}
EOF
      // DLL provided by user not in bin, so use our own footer not generated library declaration
      opts.footer = FOOTER;
      opts.generate_library_declarations = false;

      #if CPU == .X64 {
          array_add(*opts.library_search_paths, "windows/bin/x64");
      } else #if CPU == .ARM64 {
          array_add(*opts.library_search_paths, "windows/bin/arm64");
      } else {
          assert(false, "the CPU % is currently unsupported. You might be able to add support for it though!", CPU);
      }

      array_add(*opts.libraries, .{filename="SDL3"});
    } else #if OS == .LINUX {
      lib_path := String.join(#filepath, "../../build");
      array_add(*opts.library_search_paths, lib_path);
      opts.strip_flags = .FUNCTIONS_WITH_VALIST;

      output_dir := "../../src/modules/sdl3/";
      output_dir_abs := String.join(#filepath, output_dir);
      output_filename = String.join(output_dir_abs, "linux.jai");
      if !File_Utilities.file_exists(output_dir_abs) {
        File.make_directory_if_it_does_not_exist(output_dir_abs, recursive=true);
      }
      src_module_file_name := String.join(#filepath, "module.jai");
      dst_module_file_name := String.join(output_dir_abs, "module.jai");
      File_Utilities.copy_file(src_module_file_name, dst_module_file_name);
      src_callbacks_file_name := String.join(#filepath, "sdl_callbacks.jai");
      dst_callbacks_file_name := String.join(output_dir_abs, "sdl_callbacks.jai");
      File_Utilities.copy_file(src_callbacks_file_name, dst_callbacks_file_name);

      FOOTER :: #string EOF
libsdl3 :: #library "../../../build/libSDL3";
EOF;
      opts.footer = FOOTER;
      opts.generate_library_declarations = false;

      array_add(*opts.libraries, .{filename="libSDL3.so.0"});
    } else #if OS == .MACOS {
      output_filename = "macos/macos.jai";
      opts.strip_flags = .FUNCTIONS_WITH_VALIST;

      FOOTER :: #string EOF
#if CPU == .X64 {
    libsdl3 :: #library "bin/x64/libSDL3.0_dynamic";
} else #if CPU == .ARM64 {
    libsdl3 :: #library "bin/arm64/libSDL3.0_dynamic";
}
EOF;
      #if CPU == .X64 {
        array_add(*opts.library_search_paths, "macos/bin/x64");
      } else #if CPU == .ARM64 {
        array_add(*opts.library_search_paths, "macos/bin/arm64");
      } else {
        assert(false, "the CPU % is currently unsupported. You might be able to add support for it though!", CPU);
      }

      opts.footer = FOOTER;
      opts.generate_library_declarations = false;

      // We need the .a to bind but .dylib is used in runtime.
      array_add(*opts.libraries, .{filename="libSDL3.0"});
    } else {
      assert(false, "the OS % is currently unsupported. You might be able to add support for it though!", OS);
    }

    array_add(*opts.include_paths, String.join(#filepath, "../../vendored/SDL/include"));
    array_add(*opts.source_files, "SDL3/SDL.h");
    array_add(*opts.source_files, "SDL3/SDL_main.h");
    if vulkan_support {
        array_add(*opts.source_files, "SDL3/SDL_vulkan.h");
        opts.footer = sprint("#import \"Vulkan\";\n%", opts.footer);
    }

    // array_add(*strip_prefixes, "");

    opts.visitor = sdl3_visitor;
    opts.generate_compile_time_struct_checks = false;
  }

  return generate_bindings(opts, output_filename);
}

event_type_decl: *Enum;

sdl3_visitor :: (decl: *Declaration, parent_decl: *Declaration) -> Declaration_Visit_Result {
  // if parent_decl return .RECURSE;

  if vulkan_support {
    if String.begins_with(decl.name, "Vk") {
      decl.decl_flags |= .OMIT_FROM_OUTPUT;
      return .STOP;
    }
  }

  if array_find(DECLARATIONS_TO_OMIT, decl.name) {
    decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .STOP;
  }

  if decl.kind == .ENUM {
    en := cast(*Enum)decl;
    if en.name == "SDL_EventType" {
      event_type_decl = en; // Save for later
    }
  }

  // Here we replace the Uint8 type to SDL_EventType enum
  if (parent_decl &&
     parent_decl.kind == .STRUCT &&
     String.ends_with(parent_decl.name, "Event") &&
     decl.kind == .DECLARATION &&
     decl.name == "type") {
      type := New(CType);
      type.type_of_enum = event_type_decl;
      type.size = event_type_decl.type.size;
      decl.type = type;
  }

  if parent_decl == null && decl.kind == .TYPEDEF {
    // We handcraft our window flag.
    if decl.name == "SDL_WindowFlags" {
      decl.decl_flags |= .OMIT_FROM_OUTPUT;
      return .STOP;
    }

    // Also handcraft init flag.
    if decl.name == "SDL_InitFlags" {
      decl.decl_flags |= .OMIT_FROM_OUTPUT;
      return .STOP;
    }
  }

  // Remove the init flag define.
  if parent_decl == null && String.begins_with(decl.name, "SDL_INIT_") {
    decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .STOP;
  }

  return .RECURSE;
}

generate_bindings_sdl3_image :: () -> bool {

  output_filename: string;
  opts: Generate_Bindings_Options;

  {
    #if OS == .LINUX {
      lib_path := String.join(#filepath, "../../build");
      array_add(*opts.library_search_paths, lib_path);
      opts.strip_flags = .FUNCTIONS_WITH_VALIST;

      output_dir := "../../src/modules/sdl3_image/";
      output_dir_abs := String.join(#filepath, output_dir);
      output_filename = String.join(output_dir_abs, "linux.jai");
      if !File_Utilities.file_exists(output_dir_abs) {
        File.make_directory_if_it_does_not_exist(output_dir_abs, recursive=true);
      }

      HEADER :: #string EOF
#import "sdl3";
libsdl3_image :: #library "../../../build/libSDL3_image";
EOF;
      opts.header = HEADER;
      opts.generate_library_declarations = false;

      array_add(*opts.libraries, .{filename="libSDL3_image.so.0"});
    } else {
      assert(false, "the OS % is currently unsupported. You might be able to add support for it though!", OS);
    }

    array_add(*opts.include_paths, String.join(#filepath, "../../vendored/SDL/include"));
    array_add(*opts.include_paths, String.join(#filepath, "../../vendored/SDL_image/include"));
    array_add(*opts.source_files, "SDL3_image/SDL_image.h");

    // array_add(*strip_prefixes, "");

    opts.visitor = sdl3_image_visitor;
    opts.generate_compile_time_struct_checks = false;
  }

  return generate_bindings(opts, output_filename);
}

sdl3_image_visitor :: (decl: *Declaration, parent_decl: *Declaration) -> Declaration_Visit_Result {
  if !String.begins_with(decl.name, "IMG_") {
    decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .STOP;
  }

  return .RECURSE;
}

generate_bindings_sdl3_ttf :: () -> bool {

  output_filename: string;
  opts: Generate_Bindings_Options;

  {
    #if OS == .LINUX {
      lib_path := String.join(#filepath, "../../build");
      array_add(*opts.library_search_paths, lib_path);
      opts.strip_flags = .FUNCTIONS_WITH_VALIST;

      output_dir := "../../src/modules/sdl3_ttf/";
      output_dir_abs := String.join(#filepath, output_dir);
      output_filename = String.join(output_dir_abs, "linux.jai");
      if !File_Utilities.file_exists(output_dir_abs) {
        File.make_directory_if_it_does_not_exist(output_dir_abs, recursive=true);
      }

      HEADER :: #string EOF
#import "sdl3";
libsdl3_ttf :: #library "../../../build/libSDL3_ttf";
EOF;
      opts.header = HEADER;
      opts.generate_library_declarations = false;

      array_add(*opts.libraries, .{filename="libSDL3_ttf.so.0"});
    } else {
      assert(false, "the OS % is currently unsupported. You might be able to add support for it though!", OS);
    }

    array_add(*opts.include_paths, String.join(#filepath, "../../vendored/SDL/include"));
    array_add(*opts.include_paths, String.join(#filepath, "../../vendored/SDL_ttf/include"));
    array_add(*opts.source_files, "SDL3_ttf/SDL_ttf.h");

    // array_add(*strip_prefixes, "");

    opts.visitor = sdl3_ttf_visitor;
    opts.generate_compile_time_struct_checks = false;
  }

  return generate_bindings(opts, output_filename);
}

sdl3_ttf_visitor :: (decl: *Declaration, parent_decl: *Declaration) -> Declaration_Visit_Result {
  if !String.begins_with(decl.name, "TTF_") {
    decl.decl_flags |= .OMIT_FROM_OUTPUT;
    return .STOP;
  }

  return .RECURSE;
}

#scope_file

#import "Basic";
#import "Bindings_Generator";
#import "BuildCpp";
#import "Check";
#import "Compiler";
File :: #import "File";
File_Utilities :: #import "File_Utilities";
String :: #import "String";

DECLARATIONS_TO_OMIT :: string.[
  "_m_prefetch",
  "__debugbreak",
 
  /*
  Those are force-inlined functions defined in the headers, so they don't
  appear in the library and so the bindings generator complains. One way to
  address this is to automatically remove inline, compile the definitions into
  a DLL, and turn them into #c_call jai procs. However, this loses inline.
 
  The performant way is to rewrite them in pure jai code, however that
  introduces the overhead of ensuring they are updated along with any SDL
  updates we pull in.
  */
  "SDL_size_mul_check_overflow",
  "SDL_size_mul_check_overflow_builtin",
  "SDL_size_add_check_overflow",
  "SDL_size_add_check_overflow_builtin",
  "SDL_SwapFloat",
  "SDL_MostSignificantBitIndex32",
  "SDL_HasExactlyOneBitSet32",
  "SDL_RectToFRect",
  "SDL_PointInRect",
  "SDL_RectEmpty",
  "SDL_RectsEqual",
  "SDL_PointInRectFloat",
  "SDL_RectEmptyFloat",
  "SDL_RectsEqualEpsilon",
  "SDL_RectsEqualFloat",
  "SDL_main",
  "main",
  "wmain",
  "main1",
  "WinMain",
  "wWinMain",
];
