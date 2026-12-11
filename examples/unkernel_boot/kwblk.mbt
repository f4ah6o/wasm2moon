///|
/// Pure MoonBit Multi-Disk Block Device Host for unkernel (`kwblk`).
///
/// Implements `unkernel_wasm_driver_block_info`, `block_submit`, `block_reap`
/// synchronously over one or more disk images (e.g. `disk.img` -> `/dev/wda`,
/// `data.img` -> `/dev/wdb`), with write-through `pwrite`/`fsync` persistence
/// back to the host image files.

const KWBLK_OP_READ : Int = 0
const KWBLK_OP_WRITE : Int = 1
const KWBLK_OP_FLUSH : Int = 2
const KWBLK_OP_DISCARD : Int = 3
const KWBLK_OP_WRITE_ZEROES : Int = 4

///|
#borrow(path)
extern "C" fn boot_blk_open(path : Bytes) -> Int = "boot_blk_open"

///|
#borrow(data)
extern "C" fn boot_blk_pwrite_slice(
  fd : Int,
  disk_off : Int64,
  data : FixedArray[Byte],
  src_off : Int,
  len : Int,
) -> Int = "boot_blk_pwrite_slice"

///|
extern "C" fn boot_blk_pwrite_zero(
  fd : Int,
  disk_off : Int64,
  len : Int,
) -> Int = "boot_blk_pwrite_zero"

///|
extern "C" fn boot_blk_fsync(fd : Int) -> Int = "boot_blk_fsync"

///|
priv struct KwDisk {
  fd : Int
  disk : FixedArray[Byte]
  sectors : Int64
}

///|
priv struct KwBlk {
  disks : Array[KwDisk]
}

///|
fn KwBlk::new() -> KwBlk {
  { disks: [] }
}

///|
fn KwBlk::attach(self : KwBlk, path : Bytes, img : Bytes) -> Int {
  let len = img.length()
  if len < 512 {
    return -1
  }
  let aligned = (len / 512) * 512
  let disk = FixedArray::make(aligned, b'\x00')
  for i = 0; i < aligned; i = i + 1 {
    disk[i] = img[i]
  }
  let fd = boot_blk_open(path)
  let idx = self.disks.length()
  self.disks.push({ fd, disk, sectors: (aligned / 512).to_int64() })
  idx
}

///|
fn KwBlk::info(self : KwBlk, rt : @rt.Runtime, idx : Int, out_ptr : Int64) -> Int {
  if idx < 0 || idx >= self.disks.length() {
    return -1
  }
  let d = self.disks[idx]
  let p = out_ptr.to_int()
  // unkernel kwblk_init expects total size in BYTES at +0 (sets capacity to size >> 9).
  rt.mem.store_i64(p, d.disk.length().to_int64())
  rt.mem.store_i32(p + 8, 0) // flags: read-write
  rt.mem.store_i32(p + 12, 512) // logical block size
  0
}

///|
fn KwBlk::submit(self : KwBlk, rt : @rt.Runtime, req_ptr : Int64) -> Int {
  let p = req_ptr.to_int()
  let dev_idx = rt.mem.load_i32(p)
  if dev_idx < 0 || dev_idx >= self.disks.length() {
    return -19 // -ENODEV
  }
  let d = self.disks[dev_idx]
  let op = rt.mem.load_i32(p + 4)
  let sector = rt.mem.load_i64(p + 8)
  let nbytes = rt.mem.load_i64(p + 16).to_int()
  let nseg = rt.mem.load_i32(p + 24)
  let mut off = (sector * 512L).to_int()

  if op == KWBLK_OP_FLUSH {
    if d.fd >= 0 {
      ignore(boot_blk_fsync(d.fd))
    }
    return 0
  }
  if op == KWBLK_OP_DISCARD || op == KWBLK_OP_WRITE_ZEROES {
    if off >= 0 && off + nbytes <= d.disk.length() {
      for i = 0; i < nbytes; i = i + 1 {
        d.disk[off + i] = b'\x00'
      }
      if d.fd >= 0 {
        if boot_blk_pwrite_zero(d.fd, off.to_int64(), nbytes) < 0 {
          return -5
        }
      }
      return 0
    }
    return -5
  }
  if op == KWBLK_OP_READ {
    for i = 0; i < nseg; i = i + 1 {
      let sp = p + 32 + i * 16
      let addr = rt.mem.load_i64(sp).to_int()
      let len = rt.mem.load_i64(sp + 8).to_int()
      if off < 0 || off + len > d.disk.length() {
        return -5
      }
      for j = 0; j < len; j = j + 1 {
        rt.mem.data[addr + j] = d.disk[off + j]
      }
      off += len
    }
    return 0
  }
  if op == KWBLK_OP_WRITE {
    for i = 0; i < nseg; i = i + 1 {
      let sp = p + 32 + i * 16
      let addr = rt.mem.load_i64(sp).to_int()
      let len = rt.mem.load_i64(sp + 8).to_int()
      if off < 0 || off + len > d.disk.length() {
        return -5
      }
      for j = 0; j < len; j = j + 1 {
        d.disk[off + j] = rt.mem.data[addr + j]
      }
      if d.fd >= 0 && len > 0 {
        if boot_blk_pwrite_slice(d.fd, off.to_int64(), rt.mem.data, addr, len) < 0 {
          return -5
        }
      }
      off += len
    }
    return 0
  }
  -95 // -EOPNOTSUPP
}
