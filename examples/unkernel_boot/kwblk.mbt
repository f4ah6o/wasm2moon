///|
/// Pure MoonBit Block Device for unkernel (`kwblk`).
///
/// Implements `unkernel_wasm_driver_block_info`, `block_submit`, `block_reap`
/// synchronously over an in-memory buffer loaded from `disk.img` (when present).

const KWBLK_OP_READ : Int = 0
const KWBLK_OP_WRITE : Int = 1
const KWBLK_OP_FLUSH : Int = 2
const KWBLK_OP_DISCARD : Int = 3
const KWBLK_OP_WRITE_ZEROES : Int = 4

///|
priv struct KwBlk {
  enabled : Bool
  disk : FixedArray[Byte]
  sectors : Int64
}

///|
fn KwBlk::new(img : Bytes) -> KwBlk {
  let len = img.length()
  if len < 512 {
    return { enabled: false, disk: FixedArray::make(0, b'\x00'), sectors: 0L }
  }
  let aligned = (len / 512) * 512
  let disk = FixedArray::make(aligned, b'\x00')
  for i = 0; i < aligned; i = i + 1 {
    disk[i] = img[i]
  }
  { enabled: true, disk, sectors: (aligned / 512).to_int64() }
}

///|
fn KwBlk::info(self : KwBlk, rt : @rt.Runtime, idx : Int, out_ptr : Int64) -> Int {
  if idx != 0 || !self.enabled {
    return -1
  }
  let p = out_ptr.to_int()
  // unkernel kwblk_init expects total size in BYTES at +0 (sets capacity to size >> 9).
  rt.mem.store_i64(p, self.disk.length().to_int64())
  rt.mem.store_i32(p + 8, 0) // flags: read-write
  rt.mem.store_i32(p + 12, 512) // logical block size
  0
}

///|
fn KwBlk::submit(self : KwBlk, rt : @rt.Runtime, req_ptr : Int64) -> Int {
  if !self.enabled {
    return -5 // -EIO
  }
  let p = req_ptr.to_int()
  let dev_idx = rt.mem.load_i32(p)
  if dev_idx != 0 {
    return -19 // -ENODEV
  }
  let op = rt.mem.load_i32(p + 4)
  let sector = rt.mem.load_i64(p + 8)
  let nbytes = rt.mem.load_i64(p + 16).to_int()
  let nseg = rt.mem.load_i32(p + 24)
  let mut off = (sector * 512L).to_int()

  if op == KWBLK_OP_FLUSH {
    return 0
  }
  if op == KWBLK_OP_DISCARD || op == KWBLK_OP_WRITE_ZEROES {
    if off >= 0 && off + nbytes <= self.disk.length() {
      for i = 0; i < nbytes; i = i + 1 {
        self.disk[off + i] = b'\x00'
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
      if off < 0 || off + len > self.disk.length() {
        return -5
      }
      for j = 0; j < len; j = j + 1 {
        rt.mem.data[addr + j] = self.disk[off + j]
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
      if off < 0 || off + len > self.disk.length() {
        return -5
      }
      for j = 0; j < len; j = j + 1 {
        self.disk[off + j] = rt.mem.data[addr + j]
      }
      off += len
    }
    return 0
  }
  -95 // -EOPNOTSUPP
}
