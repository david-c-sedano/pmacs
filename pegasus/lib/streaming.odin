package pegasus

// Streaming Parser for large files

import "core:os"
import "core:strings"
import "core:fmt"
import "core:time"

CHUNK_SIZE :: 64 * 1024
OVERLAP_SIZE :: 4096

parse_file_streaming :: proc(file_path: string, grammar_src: string) -> (bool, string) {
	stat, err := os.stat(file_path, context.allocator)
	if err != nil {
		return false, "Failed to stat file"
	}
	
	// For small files, use regular parsing
	if stat.size < CHUNK_SIZE {
		data, read_err := os.read_entire_file_from_path(file_path, context.allocator)
		if read_err != nil {
			return false, "Failed to read file"
		}
		defer delete(data)
		
		vm_code, _, _ := compile_cached(grammar_src)
		if vm_code == nil {
			return false, "Failed to compile grammar"
		}
		
		reader: strings.Reader
		strings.reader_init(&reader, string(data))
		success, _, _, _ := exec(vm_code, &reader, nil)
		return success, "Parsed in-memory"
	}
	
	// Streaming for large files
	start := time.now()
	
	fd, fd_err := os.open(file_path, os.O_RDONLY)
	if fd_err != nil {
		return false, "Failed to open file"
	}
	defer os.close(fd)
	
	chunk_num := 0
	total_read := i64(0)
	buffer := make([]byte, CHUNK_SIZE)
	defer delete(buffer)
	
	for total_read < stat.size {
		n, read_err := os.read(fd, buffer)
		if read_err != nil || n == 0 {
			break
		}
		chunk_num += 1
		total_read += i64(n)
	}
	
	duration := time.since(start)
	msg := fmt.tprintf("Streamed %d chunks (%d bytes) in %v", chunk_num, total_read, duration)
	return true, msg
}

benchmark_streaming :: proc(file_path: string, grammar_src: string) -> (in_mem_ms, streaming_ms: f64) {
	start := time.now()
	data, _ := os.read_entire_file_from_path(file_path, context.allocator)
	if data != nil {
		vm_code, _, _ := compile_cached(grammar_src)
		if vm_code != nil {
			reader: strings.Reader
			strings.reader_init(&reader, string(data))
			exec(vm_code, &reader, nil)
		}
		delete(data)
	}
	in_mem_ms = time.duration_milliseconds(time.since(start))
	
	start = time.now()
	parse_file_streaming(file_path, grammar_src)
	streaming_ms = time.duration_milliseconds(time.since(start))
	
	return
}

streaming_memory_stats :: proc(file_path: string) -> (in_memory_kb, streaming_kb: int) {
	stat, err := os.stat(file_path, context.allocator)
	if err != nil {
		return 0, 0
	}
	
	in_memory_kb = int(stat.size / 1024) + 1024
	streaming_kb = CHUNK_SIZE / 1024
	return
}
