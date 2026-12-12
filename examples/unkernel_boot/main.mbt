///|
#borrow(path)
extern "C" fn boot_read_file(path : Bytes) -> Bytes = "boot_read_file"

///|
extern "C" fn boot_embedded_data() -> Bytes = "boot_embedded_data"

///|
extern "C" fn boot_embedded_initrd() -> Bytes = "boot_embedded_initrd"

///|
extern "C" fn boot_embedded_disk() -> Bytes = "boot_embedded_disk"

///|
extern "C" fn boot_embedded_data_img() -> Bytes = "boot_embedded_data_img"

///|
#borrow(data)
extern "C" fn boot_write_stdout(data : Bytes, len : Int) -> Unit = "boot_write_stdout"

///|
extern "C" fn boot_clock_ns(clock_id : Int) -> Int64 = "boot_clock_ns"

///|
extern "C" fn boot_read_stdin(max_len : Int) -> Bytes = "boot_read_stdin"

///|
extern "C" fn boot_poll_stdin(timeout_ms : Int) -> Int = "boot_poll_stdin"

///|
extern "C" fn boot_exit(code : Int) -> Unit = "boot_exit"

///|
#borrow(rt)
extern "C" fn boot_pin_immortal_rt(rt : @rt.Runtime) -> Unit = "boot_pin_immortal"
#borrow(mem)
extern "C" fn boot_pin_immortal_mem(mem : @rt.Memory) -> Unit = "boot_pin_immortal_mem_all"
#borrow(host)
extern "C" fn boot_pin_immortal_host(host : @rt.Host) -> Unit = "boot_pin_immortal"

extern "C" fn boot_sched_init(
  fork_fn : FuncRef[(Int64, Int64) -> Unit],
) -> Unit = "boot_sched_init"

///|
extern "C" fn boot_wasm_switch_to(
  prev : Int64,
  next : Int64,
  is_new : Int,
  prev_dead : Int,
) -> Int64 = "boot_wasm_switch_to"

///|
let active_module : Ref[@boot.Module?] = Ref(None)

///|
fn ret_from_fork_trampoline(prev : Int64, next : Int64) -> Unit {
  match active_module.val {
    Some(m) => m.ret_from_fork(prev, next)
    None => abort("ret_from_fork called before Module initialization")
  }
}

///|
fn write_cstr(mem : @rt.Memory, addr : Int, s : Bytes) -> Unit {
  mem.write_bytes(addr, s)
  mem.store_8(addr + s.length(), 0)
}

///|
fn load_kernel_asset(embedded : Bytes, path : Bytes) -> (Bytes, String) {
  if embedded.length() > 0 {
    (embedded, "embedded")
  } else {
    (boot_read_file(path), "file")
  }
}

///|
fn load_disk_asset(path : Bytes, embedded : Bytes) -> (Bytes, String) {
  let external = boot_read_file(path)
  if external.length() > 0 {
    (external, "file")
  } else if embedded.length() > 0 {
    (embedded, "embedded")
  } else {
    (b"", "none")
  }
}

///|
fn main {
  println("[moon-linux] Loading data.bin and initrd.bin...")
  let (data_bin, data_src) = load_kernel_asset(boot_embedded_data(), b"data.bin")
  let (initrd_bin, initrd_src) = load_kernel_asset(
    boot_embedded_initrd(),
    b"initrd.bin",
  )
  println(
    "[moon-linux] data.bin=\{data_bin.length()} bytes (\{data_src}), initrd.bin=\{initrd_bin.length()} bytes (\{initrd_src})",
  )

  let arg0 = b"vmlinux"
  let arg1 = b"console=hvc0 rdinit=/init"
  let initrd_pos : Ref[Int] = Ref(0)
  let initrd_open : Ref[Bool] = Ref(false)
  let rng_state : Ref[Int64] = Ref(0x123456789ABCDEF0L)
  let vsock = VsockHost::new()
  let kwblk = KwBlk::new()
  let (disk_img, disk_src) = load_disk_asset(b"disk.img", boot_embedded_disk())
  let d0 = kwblk.attach(b"disk.img", disk_img)
  if d0 >= 0 {
    println(
      "[moon-linux] Attached kwblk#\{d0} disk.img (\{disk_img.length()} bytes, src=\{disk_src}, fd=\{kwblk.disks[d0].fd})",
    )
  }
  let (data_img, data_img_src) = load_disk_asset(
    b"data.img",
    boot_embedded_data_img(),
  )
  let d1 = kwblk.attach(b"data.img", data_img)
  if d1 >= 0 {
    println(
      "[moon-linux] Attached kwblk#\{d1} data.img (\{data_img.length()} bytes, src=\{data_img_src}, fd=\{kwblk.disks[d1].fd})",
    )
  }

  let host : @rt.Host = {
    unkernel_wasm_switch_to: fn(_rt, prev, next, is_new, prev_dead) {
      boot_wasm_switch_to(prev, next, is_new, prev_dead)
    },
    unkernel_wasm_snapshot_point: fn(_rt, _a, _b, _c, _d) { 0 },
    unkernel_wasm_dump_stacktrace: fn(_rt, _a, _b) { () },
    wasi_snapshot_preview1_random_get: fn(rt, buf, len) {
      for i = 0; i < len; i = i + 1 {
        let mut x = rng_state.val
        x = x ^ (x << 13)
        x = x ^ (x.reinterpret_as_uint64() >> 7).reinterpret_as_int64()
        x = x ^ (x << 17)
        rng_state.val = x
        rt.mem.store_8(buf + i, (x & 0xFFL).to_int())
      }
      0
    },
    wasi_snapshot_preview1_clock_time_get: fn(rt, id, _prec, out_ptr) {
      rt.mem.store_i64(out_ptr, boot_clock_ns(id))
      0
    },
    wasi_snapshot_preview1_proc_exit: fn(_rt, code) {
      println("\n[moon-linux] proc_exit(\{code})")
      boot_exit(code)
    },
    wasi_snapshot_preview1_fd_write: fn(rt, fd, iovs, iovs_len, nwritten_ptr) {
      let mut total = 0
      for i = 0; i < iovs_len; i = i + 1 {
        let ptr = rt.mem.load_i32(iovs + i * 8)
        let len = rt.mem.load_i32(iovs + i * 8 + 4)
        if (fd == 1 || fd == 2) && len > 0 {
          let buf = FixedArray::make(len, b'\x00')
          for j = 0; j < len; j = j + 1 {
            buf[j] = rt.mem.data[ptr + j]
          }
          boot_write_stdout(Bytes::from_array(buf), len)
        }
        total += len
      }
      rt.mem.store_i32(nwritten_ptr, total)
      0
    },
    wasi_snapshot_preview1_fd_read: fn(rt, fd, iovs, iovs_len, nread_ptr) {
      if fd == 4 && initrd_open.val {
        let mut total = 0
        for i = 0; i < iovs_len; i = i + 1 {
          let ptr = rt.mem.load_i32(iovs + i * 8)
          let len = rt.mem.load_i32(iovs + i * 8 + 4)
          let rem = initrd_bin.length() - initrd_pos.val
          let n = if len < rem { len } else { rem }
          if n > 0 {
            rt.mem.write_slice(ptr, initrd_bin, initrd_pos.val, n)
            initrd_pos.val = initrd_pos.val + n
            total += n
          }
        }
        rt.mem.store_i32(nread_ptr, total)
        0
      } else if fd == 0 {
        let mut total = 0
        for i = 0; i < iovs_len; i = i + 1 {
          let ptr = rt.mem.load_i32(iovs + i * 8)
          let len = rt.mem.load_i32(iovs + i * 8 + 4)
          if len > 0 {
            let chunk = boot_read_stdin(len)
            let n = chunk.length()
            if n > 0 {
              rt.mem.write_slice(ptr, chunk, 0, n)
              total += n
            }
            if n < len {
              break
            }
          }
        }
        rt.mem.store_i32(nread_ptr, total)
        if total > 0 { 0 } else { 6 }
      } else {
        rt.mem.store_i32(nread_ptr, 0)
        6 // EAGAIN
      }
    },
    wasi_snapshot_preview1_poll_oneoff: fn(rt, in_ptr, out_ptr, nsub, nevents) {
      let mut wait_ms = 5
      let mut has_fd0 = false
      let mut fd0_ud : Int64 = 0L
      let mut clk_ud : Int64 = 0L
      let mut has_clk = false
      for i = 0; i < nsub; i = i + 1 {
        let sub = in_ptr + i * 48
        let ud = rt.mem.load_i64(sub)
        let tag = rt.mem.load_i8_u(sub + 8)
        if tag == 0 {
          has_clk = true
          clk_ud = ud
          let timeout_ns = rt.mem.load_i64(sub + 24)
          let flags = rt.mem.load_i16_u(sub + 40)
          let rem_ns = if (flags & 1) != 0 {
            let now = boot_clock_ns(1)
            if timeout_ns > now { timeout_ns - now } else { 0L }
          } else {
            timeout_ns
          }
          let ms = (rem_ns / 1000000L).to_int()
          if ms < wait_ms {
            wait_ms = if ms < 0 { 0 } else { ms }
          }
        } else if tag == 1 {
          let f = rt.mem.load_i32(sub + 16)
          if f == 0 {
            has_fd0 = true
            fd0_ud = ud
          }
        }
      }
      if vsock.has_rx() { wait_ms = 0 }
      let ready = boot_poll_stdin(wait_ms)
      let mut n = 0
      if has_fd0 && ready != 0 {
        let ev = out_ptr + n * 32
        rt.mem.fill(ev, 0, 32)
        rt.mem.store_i64(ev, fd0_ud)
        rt.mem.store_8(ev + 10, 1)
        rt.mem.store_i64(ev + 16, 1L)
        n += 1
      } else if has_clk {
        let ev = out_ptr + n * 32
        rt.mem.fill(ev, 0, 32)
        rt.mem.store_i64(ev, clk_ud)
        rt.mem.store_8(ev + 10, 0)
        n += 1
      }
      rt.mem.store_i32(nevents, n)
      0
    },
    wasi_snapshot_preview1_sched_yield: fn(_rt) { 0 },
    wasi_snapshot_preview1_args_sizes_get: fn(rt, argc_ptr, size_ptr) {
      rt.mem.store_i32(argc_ptr, 2)
      rt.mem.store_i32(size_ptr, arg0.length() + 1 + arg1.length() + 1)
      0
    },
    wasi_snapshot_preview1_args_get: fn(rt, argv_ptr, buf_ptr) {
      let p0 = buf_ptr
      let p1 = buf_ptr + arg0.length() + 1
      rt.mem.store_i32(argv_ptr, p0)
      rt.mem.store_i32(argv_ptr + 4, p1)
      write_cstr(rt.mem, p0, arg0)
      write_cstr(rt.mem, p1, arg1)
      0
    },
    wasi_snapshot_preview1_fd_prestat_get: fn(rt, fd, buf) {
      if fd == 3 {
        rt.mem.store_i32(buf, 0)
        rt.mem.store_i32(buf + 4, 1)
        0
      } else {
        8
      }
    },
    wasi_snapshot_preview1_path_open: fn(
      rt,
      dirfd,
      _dirflags,
      path_ptr,
      path_len,
      _oflags,
      _fs_rights_base,
      _fs_rights_inh,
      _fdflags,
      opened_fd_ptr,
    ) {
      if dirfd == 3 && path_len == 6 {
        if rt.mem.data[path_ptr] == b'i' && rt.mem.data[path_ptr + 5] == b'd' {
          initrd_open.val = true
          initrd_pos.val = 0
          rt.mem.store_i32(opened_fd_ptr, 4)
          return 0
        }
      }
      44
    },
    wasi_snapshot_preview1_fd_close: fn(_rt, fd) {
      if fd == 4 {
        initrd_open.val = false
      }
      0
    },
    wasi_snapshot_preview1_fd_filestat_get: fn(rt, fd, buf) {
      if fd == 4 && initrd_open.val {
        rt.mem.fill(buf, 0, 64)
        rt.mem.store_8(buf + 16, 4)
        rt.mem.store_i64(buf + 32, initrd_bin.length().to_int64())
        0
      } else {
        8
      }
    },
    unkernel_wasm_driver_fb_init: fn(_rt) { 0L },
    unkernel_wasm_driver_fb_mode: fn(_rt) { 0 },
    unkernel_wasm_driver_fb_attach: fn(_rt, _a, _b, _c, _d, _e) { -1 },
    unkernel_wasm_driver_virtio_init: fn(_rt, _a) { -1 },
    unkernel_wasm_driver_virtio_features: fn(_rt, _a) { 0L },
    unkernel_wasm_driver_virtio_set_features: fn(_rt, _a, _b) { 0 },
    unkernel_wasm_driver_virtio_config: fn(_rt, _a, _b, _c, _d, _e) { () },
    unkernel_wasm_driver_virtio_status: fn(_rt, _a, _b) { () },
    unkernel_wasm_driver_virtio_queue_max: fn(_rt, _a, _b) { 0 },
    unkernel_wasm_driver_virtio_queue_set: fn(_rt, _a, _b, _c, _d, _e, _f) { 0 },
    unkernel_wasm_driver_virtio_interrupt: fn(_rt, _a) { 0 },
    unkernel_wasm_driver_virtio_notify: fn(_rt, _a, _b) { () },
    unkernel_wasm_driver_console_size: fn(_rt) { (24 << 16) | 80 },
    unkernel_wasm_driver_serial_init: fn(_rt) { 0 },
    unkernel_wasm_driver_serial_set_signals: fn(_rt, _a, _b) { () },
    unkernel_wasm_driver_serial_status: fn(_rt, _a) { 0 },
    unkernel_wasm_driver_serial_read: fn(_rt, _a, _b, _c) { 0 },
    unkernel_wasm_driver_serial_write: fn(_rt, _a, _b, _c) { 0 },
    unkernel_wasm_driver_serial_open: fn(_rt, _a) { -1 },
    unkernel_wasm_driver_serial_close: fn(_rt, _a) { () },
    unkernel_wasm_driver_serial_config: fn(_rt, _a, _b, _c) { () },
    unkernel_wasm_driver_block_info: fn(rt, idx, out) { kwblk.info(rt, idx, out) },
    unkernel_wasm_driver_block_reap: fn(_rt) { 0L },
    unkernel_wasm_driver_block_submit: fn(rt, req) { kwblk.submit(rt, req) },
    unkernel_wasm_driver_shm_init: fn(_rt, _a) { -1 },
    unkernel_wasm_driver_shm_request: fn(_rt, _a, _b) { -1 },
    unkernel_wasm_driver_shm_reply: fn(_rt, _a, _b) { () },
    unkernel_wasm_driver_shm_detach: fn(_rt, _a) { () },
    unkernel_wasm_driver_shm_attach: fn(_rt, _a, _b, _c, _d, _e, _f) { () },
    unkernel_wasm_driver_net_init: fn(_rt, _a) { 0L },
    unkernel_wasm_driver_net_rx_len: fn(_rt) { 0L },
    unkernel_wasm_driver_net_recv: fn(_rt, _a, _b) { 0L },
    unkernel_wasm_driver_net_send: fn(_rt, _a, _b) { 0L },
    unkernel_wasm_driver_usb_init: fn(_rt) { 0 },
    unkernel_wasm_driver_usb_port: fn(_rt, _a) { 0 },
    unkernel_wasm_driver_usb_cancel: fn(_rt, _a) { () },
    unkernel_wasm_driver_usb_port_op: fn(_rt, _a, _b) { 0 },
    unkernel_wasm_driver_usb_reap: fn(_rt, _a, _b) { 0 },
    unkernel_wasm_driver_usb_changed: fn(_rt) { 0 },
    unkernel_wasm_driver_usb_submit: fn(_rt, _a) { -1 },
    unkernel_wasm_driver_input_init: fn(_rt) { 0L },
    unkernel_wasm_driver_input_read: fn(_rt, _a, _b) { 0L },
    unkernel_wasm_driver_input_state: fn(_rt, _a) { () },
    unkernel_wasm_driver_camera_init: fn(_rt) { 0L },
    unkernel_wasm_driver_camera_frame: fn(_rt, _a, _b, _c, _d) { 0L },
    unkernel_wasm_driver_camera_stream: fn(_rt, _a, _b, _c, _d, _e, _f, _g) { () },
    unkernel_wasm_driver_bt_init: fn(_rt) { 0 },
    unkernel_wasm_driver_bt_status: fn(_rt) { 0 },
    unkernel_wasm_driver_bt_info: fn(_rt, _a) { 0 },
    unkernel_wasm_driver_bt_rx_len: fn(_rt, _a) { 0 },
    unkernel_wasm_driver_bt_recv: fn(_rt, _a, _b, _c) { 0 },
    unkernel_wasm_driver_bt_open: fn(_rt, _a) { -1 },
    unkernel_wasm_driver_bt_close: fn(_rt, _a) { () },
    unkernel_wasm_driver_bt_send: fn(_rt, _a, _b, _c) { 0 },
    unkernel_wasm_driver_sound_init: fn(_rt) { 0L },
    unkernel_wasm_driver_sound_capture_event: fn(_rt, _a, _b, _c, _d) { () },
    unkernel_wasm_driver_sound_event: fn(_rt, _a, _b, _c, _d) { () },
    unkernel_wasm_driver_sound_read: fn(_rt, _a, _b) { 0L },
    unkernel_wasm_driver_sound_write: fn(_rt, _a, _b) { 0L },
    unkernel_wasm_driver_vsock_init: fn(_rt, _cid, _max_pkt) { 0 },
    unkernel_wasm_driver_vsock_send: fn(rt, hdr, data, len) {
      vsock.send(rt, hdr, data, len)
    },
    unkernel_wasm_driver_vsock_rx_len: fn(_rt) { vsock.rx_len() },
    unkernel_wasm_driver_vsock_recv: fn(rt, buf, len) {
      vsock.recv(rt, buf, len)
    },
    unkernel_wasm_driver_vsock_keep: fn(_rt, _a, _b) { 0 },
    unkernel_kw_host_jit_caps: fn(_rt) { 0 },
    unkernel_kw_host_jit_free: fn(_rt, _a) { () },
    unkernel_kw_host_jit_compile: fn(_rt, _a, _b, _c, _d) { -1 },
  }

  println("[moon-linux] Instantiating Pure MoonBit Linux kernel module...")
  let m = @boot.Module::new(host~, data_bin~)
  boot_pin_immortal_rt(m.rt)
  ignore(m.rt.mem.grow(1024))
  boot_pin_immortal_mem(m.rt.mem)
  boot_pin_immortal_host(m.rt.host)
  active_module.val = Some(m)
  boot_sched_init(fn(prev, next) { ret_from_fork_trampoline(prev, next) })

  let abi = m.kw_abi_version()
  println("[moon-linux] kw_abi_version() = \{abi}")
  println("[moon-linux] Calling _start()...")
  m._start()
}
