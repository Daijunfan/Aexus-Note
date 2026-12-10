//! Synchronous RichEdit byte-stream callbacks. The buffers stay at their current
//! addresses until the owning EM_STREAMIN / EM_STREAMOUT SendMessageW returns.

use windows::Win32::UI::Controls::RichEdit::EDITSTREAM;

pub(super) struct InputBuffer<'a> {
    bytes: &'a [u8],
    position: usize,
}

impl<'a> InputBuffer<'a> {
    pub(super) fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, position: 0 }
    }

    pub(super) fn descriptor(&mut self) -> EDITSTREAM {
        EDITSTREAM {
            dwCookie: self as *mut Self as usize,
            dwError: 0,
            pfnCallback: Some(read_callback),
        }
    }
}

#[derive(Default)]
pub(super) struct OutputBuffer {
    bytes: Vec<u8>,
}

impl OutputBuffer {
    pub(super) fn descriptor(&mut self) -> EDITSTREAM {
        EDITSTREAM {
            dwCookie: self as *mut Self as usize,
            dwError: 0,
            pfnCallback: Some(write_callback),
        }
    }

    pub(super) fn into_bytes(self) -> Vec<u8> {
        self.bytes
    }
}

pub(super) fn stream_result(stream: &EDITSTREAM, operation: &str) -> Result<(), String> {
    // EDITSTREAM is packed on 64-bit Windows; copy the field instead of taking
    // an unaligned reference through format!'s argument expansion.
    let error = stream.dwError;
    if error == 0 {
        Ok(())
    } else {
        Err(format!("RichEdit could not {operation} RTF (native error {error})."))
    }
}

unsafe extern "system" fn read_callback(cookie: usize, buffer: *mut u8, count: i32, copied: *mut i32) -> u32 {
    if copied.is_null() {
        return 1;
    }
    // SAFETY: RichEdit supplies the writable count pointer for this callback.
    unsafe { *copied = 0 };
    if cookie == 0 || count < 0 || (count > 0 && buffer.is_null()) {
        return 1;
    }
    // SAFETY: The cookie is the still-live, exclusively borrowed InputBuffer
    // provided to a synchronous SendMessageW call on this thread.
    let input = unsafe { &mut *(cookie as *mut InputBuffer<'_>) };
    let Some(remaining) = input.bytes.get(input.position..) else {
        return 1;
    };
    let length = remaining.len().min(count as usize);
    if length > 0 {
        // SAFETY: Both buffers contain at least length bytes and do not overlap.
        unsafe { std::ptr::copy_nonoverlapping(remaining.as_ptr(), buffer, length) };
    }
    input.position += length;
    // SAFETY: length <= count <= i32::MAX; copied remains writable.
    unsafe { *copied = length as i32 };
    0
}

unsafe extern "system" fn write_callback(cookie: usize, buffer: *mut u8, count: i32, copied: *mut i32) -> u32 {
    if copied.is_null() {
        return 1;
    }
    // SAFETY: RichEdit supplies the writable count pointer for this callback.
    unsafe { *copied = 0 };
    if cookie == 0 || count < 0 || (count > 0 && buffer.is_null()) {
        return 1;
    }
    if count == 0 {
        return 0;
    }
    // SAFETY: The cookie remains exclusively borrowed until SendMessageW returns.
    let output = unsafe { &mut *(cookie as *mut OutputBuffer) };
    let length = count as usize;
    if output.bytes.try_reserve(length).is_err() {
        return 1;
    }
    // SAFETY: RichEdit promises count readable bytes during this callback.
    let bytes = unsafe { std::slice::from_raw_parts(buffer, length) };
    output.bytes.extend_from_slice(bytes);
    // SAFETY: copied remains writable and all count bytes were accepted.
    unsafe { *copied = count };
    0
}
