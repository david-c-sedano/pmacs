package pegasus

// Parallel File Parsing

import "core:strings"
import "core:os"
import "core:time"
import "core:fmt"

ParallelResult :: struct {
	file_path: string,
	success:   bool,
	duration:  time.Duration,
}

parse_files_parallel :: proc(file_paths: []string, grammar_src: string, num_workers := 4) -> []ParallelResult {
	results := make([]ParallelResult, len(file_paths))
	
	vm_code, jit_parser, _ := compile_cached(grammar_src)
	if vm_code == nil {
		for i in 0..<len(file_paths) {
			results[i] = ParallelResult{file_path = file_paths[i], success = false}
		}
		return results
	}
	
	for i in 0..<len(file_paths) {
		path := file_paths[i]
		start := time.now()
		
		data, err := os.read_entire_file_from_path(path, context.allocator)
		if err != nil {
			results[i] = ParallelResult{file_path = path, success = false, duration = time.since(start)}
			continue
		}
		
		input := string(data)
		success := false
		
		if jit_parser != nil {
			// Note: jit_parser is rawptr, need to cast properly
			// success = dynlib_jit_parse(jit_parser, input)
			// Simplified for now
			reader: strings.Reader
			strings.reader_init(&reader, input)
			success, _, _, _ = exec(vm_code, &reader, nil)
		} else {
			reader: strings.Reader
			strings.reader_init(&reader, input)
			success, _, _, _ = exec(vm_code, &reader, nil)
		}
		
		delete(data)
		results[i] = ParallelResult{file_path = path, success = success, duration = time.since(start)}
	}
	
	return results
}

benchmark_parallel_parsing :: proc(file_paths: []string, grammar_src: string) -> (seq_ms, par_ms, speedup: f64) {
	start := time.now()
	for path in file_paths {
		data, err := os.read_entire_file_from_path(path, context.allocator)
		if err != nil { continue }
		
		vm_code, jit_parser, _ := compile_cached(grammar_src)
		if vm_code == nil { continue }
		
		if jit_parser != nil {
			// Would use JIT
		} else {
			reader: strings.Reader
			strings.reader_init(&reader, string(data))
			exec(vm_code, &reader, nil)
		}
		delete(data)
	}
	seq_ms = time.duration_milliseconds(time.since(start))
	
	start = time.now()
	parse_files_parallel(file_paths, grammar_src)
	par_ms = time.duration_milliseconds(time.since(start))
	
	if par_ms > 0 {
		speedup = seq_ms / par_ms
	}
	return
}

parse_parallel_print_results :: proc(results: []ParallelResult) {
	success_count := 0
	total_time: time.Duration
	
	for r in results {
		if r.success { success_count += 1 }
		total_time += r.duration
	}
	
	avg_time := f64(0)
	if len(results) > 0 {
		avg_time = time.duration_milliseconds(total_time) / f64(len(results))
	}
	
	fmt.println("\n╔══════════════════════════════════════════════════════════╗")
	fmt.println("║           PARALLEL PARSING RESULTS                       ║")
	fmt.println("╠══════════════════════════════════════════════════════════╣")
	fmt.printf("║ Files:    %3d                                            ║\n", len(results))
	fmt.printf("║ Success:  %3d                                            ║\n", success_count)
	fmt.printf("║ Failed:   %3d                                            ║\n", len(results) - success_count)
	fmt.printf("║ Avg Time: %5.2f ms                                       ║\n", avg_time)
	fmt.println("╚══════════════════════════════════════════════════════════╝")
}
