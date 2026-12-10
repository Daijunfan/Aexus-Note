//! Same-thread, never-shown native RichEdit host. No window is activated,
//! focused, shown, or connected to the clipboard by this adapter.

use std::{marker::PhantomData, mem::size_of, rc::Rc};

use windows::{
    core::w,
    Win32::{
        Foundation::{FreeLibrary, COLORREF, HMODULE, HWND, LPARAM, WPARAM},
        Graphics::Gdi::{GetObjectW, GetStockObject, ANSI_FIXED_FONT, LOGFONTW},
        System::{
            LibraryLoader::{LoadLibraryExW, LOAD_LIBRARY_SEARCH_SYSTEM32},
            Ole::{OleInitialize, OleUninitialize},
        },
        UI::{
            Controls::RichEdit::{
                CHARFORMAT2W, CHARFORMATW, CHARRANGE, CFM_CHARSET, CFM_COLOR,
                CFM_FACE, CFM_SIZE, CFM_WEIGHT, EM_EXLIMITTEXT, EM_EXSETSEL,
                EM_GETTEXTEX, EM_GETTEXTLENGTHEX, EM_SETCHARFORMAT, EM_STREAMIN,
                EM_STREAMOUT, GETTEXTEX, GETTEXTLENGTHEX, GTL_NUMCHARS,
                GTL_PRECISE, GTL_USECRLF, GT_USECRLF, MSFTEDIT_CLASS,
                SCF_SELECTION, SF_RTF, SF_TEXT, SF_UNICODE,
            },
            WindowsAndMessaging::{
                CreateWindowExW, DestroyWindow, SendMessageW, SystemParametersInfoW,
                ES_MULTILINE, NONCLIENTMETRICSW, SPI_GETNONCLIENTMETRICS,
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, WINDOW_STYLE,
                WS_EX_NOACTIVATE, WS_EX_TOOLWINDOW, WS_POPUP,
            },
        },
    },
};

use super::{document::{ExportSpan, FontWeight}, windows_stream::{InputBuffer, OutputBuffer, stream_result}};

struct Apartment;
impl Drop for Apartment {
    fn drop(&mut self) {
        // SAFETY: The host's dedicated thread successfully initialized OLE once.
        unsafe { OleUninitialize() };
    }
}

struct Library(HMODULE);
impl Drop for Library {
    fn drop(&mut self) {
        // SAFETY: The host window has already been destroyed before this field.
        let _ = unsafe { FreeLibrary(self.0) };
    }
}

pub(super) struct NativeControl {
    window: HWND,
    _library: Library,
    _apartment: Apartment,
    _same_thread: PhantomData<Rc<()>>,
}

impl NativeControl {
    pub(super) fn new() -> Result<Self, String> {
        // SAFETY: windows::native_worker always provides a new dedicated thread.
        // No COM/OLE object or HWND ever escapes that scoped worker.
        unsafe { OleInitialize(None) }
            .map_err(|error| format!("Cannot initialize native rich text: {error}"))?;
        let apartment = Apartment;
        // SAFETY: The fixed DLL name is resolved only in Windows' system folder.
        let library = Library(unsafe {
            LoadLibraryExW(w!("msftedit.dll"), None, LOAD_LIBRARY_SEARCH_SYSTEM32)
        }.map_err(|error| format!("Windows RichEdit is unavailable: {error}"))?);
        // SAFETY: RichEdit registers this class when its DLL loads. No WS_VISIBLE
        // flag is supplied; NOACTIVATE and TOOLWINDOW prevent foreground behavior.
        let window = unsafe {
            CreateWindowExW(
                WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, MSFTEDIT_CLASS, w!(""),
                WS_POPUP | WINDOW_STYLE(ES_MULTILINE as u32),
                0, 0, 0, 0, None, None, None, None,
            )
        }.map_err(|error| format!("Cannot create the native rich-text engine: {error}"))?;
        let control = Self {
            window, _library: library, _apartment: apartment, _same_thread: PhantomData,
        };
        control.message(EM_EXLIMITTEXT, 0, i32::MAX as isize);
        Ok(control)
    }

    pub(super) fn read_rtf(&self, bytes: &[u8]) -> Result<String, String> {
        let mut input = InputBuffer::new(bytes);
        let mut stream = input.descriptor();
        self.message(EM_STREAMIN, SF_RTF as usize, (&mut stream as *mut _) as isize);
        stream_result(&stream, "decode")?;

        let length_options = GETTEXTLENGTHEX {
            flags: GTL_PRECISE | GTL_NUMCHARS | GTL_USECRLF, codepage: 1200,
        };
        let length = self.message(
            EM_GETTEXTLENGTHEX, (&length_options as *const _) as usize, 0,
        );
        let length = usize::try_from(length)
            .map_err(|_| "RichEdit could not measure the decoded text.".to_owned())?;
        let capacity = length.checked_add(1)
            .ok_or_else(|| "Decoded RTF exceeds the native text range.".to_owned())?;
        let byte_count = capacity.checked_mul(size_of::<u16>())
            .and_then(|count| u32::try_from(count).ok())
            .ok_or_else(|| "Decoded RTF exceeds the native buffer range.".to_owned())?;
        let mut buffer = Vec::<u16>::new();
        buffer.try_reserve_exact(capacity)
            .map_err(|_| "Cannot allocate the decoded RTF text.".to_owned())?;
        buffer.resize(capacity, 0);
        let options = GETTEXTEX {
            cb: byte_count, flags: GT_USECRLF, codepage: 1200, ..Default::default()
        };
        let written = self.message(
            EM_GETTEXTEX, (&options as *const _) as usize, buffer.as_mut_ptr() as isize,
        );
        let written = usize::try_from(written).ok().filter(|count| *count < capacity)
            .ok_or_else(|| "RichEdit returned an invalid decoded text length.".to_owned())?;
        String::from_utf16(&buffer[..written])
            .map_err(|_| "RichEdit returned invalid Unicode text.".into())
    }

    pub(super) fn write_rtf(&self, spans: &[ExportSpan]) -> Result<Vec<u8>, String> {
        let mut text = Vec::new();
        let mut ranges = Vec::with_capacity(spans.len());
        for span in spans {
            if span.text.contains('\0') {
                return Err("Windows RichEdit cannot export embedded NUL text.".into());
            }
            let start = i32::try_from(text.len())
                .map_err(|_| "The note exceeds the native RTF text range.".to_owned())?;
            // RichEdit character positions count UTF-16 units with one CR per
            // paragraph. Convert before measuring ranges, including astral text.
            let native_text = span.text.replace("\r\n", "\n").replace('\n', "\r");
            text.extend(native_text.encode_utf16());
            let end = i32::try_from(text.len())
                .map_err(|_| "The note exceeds the native RTF text range.".to_owned())?;
            ranges.push((CHARRANGE { cpMin: start, cpMax: end }, span));
        }
        // Explicit plain UTF-16 streaming prevents a note beginning with an RTF
        // header from being interpreted as markup by WM_SETTEXT's auto-detection.
        let bytes: Vec<u8> = text.iter().flat_map(|unit| unit.to_le_bytes()).collect();
        let mut input = InputBuffer::new(&bytes);
        let mut stream = input.descriptor();
        self.message(EM_STREAMIN, (SF_TEXT | SF_UNICODE) as usize, (&mut stream as *mut _) as isize);
        stream_result(&stream, "load note text for")?;
        let fonts = FontFaces::read()?;
        for (range, span) in ranges {
            let face = if span.monospaced { &fonts.fixed } else { &fonts.system };
            let format = CHARFORMAT2W {
                Base: CHARFORMATW {
                    cbSize: size_of::<CHARFORMAT2W>() as u32,
                    dwMask: CFM_SIZE | CFM_FACE | CFM_WEIGHT | CFM_COLOR | CFM_CHARSET,
                    yHeight: i32::from(span.points) * 20,
                    crTextColor: COLORREF(0), bCharSet: face.lfCharSet,
                    szFaceName: face.lfFaceName, ..Default::default()
                },
                wWeight: match span.weight {
                    FontWeight::Regular => 400,
                    FontWeight::Semibold => 600,
                    FontWeight::Bold => 700,
                },
                ..Default::default()
            };
            self.message(EM_EXSETSEL, 0, (&range as *const _) as isize);
            if self.message(EM_SETCHARFORMAT, SCF_SELECTION as usize, (&format as *const _) as isize) == 0 {
                return Err("RichEdit could not apply the native paragraph font.".into());
            }
        }
        let mut output = OutputBuffer::default();
        let mut stream = output.descriptor();
        self.message(EM_STREAMOUT, SF_RTF as usize, (&mut stream as *mut _) as isize);
        stream_result(&stream, "encode")?;
        let bytes = output.into_bytes();
        if !bytes.starts_with(b"{\\rtf") {
            return Err("RichEdit did not produce a genuine RTF document.".into());
        }
        Ok(bytes)
    }

    fn message(&self, message: u32, word: usize, parameter: isize) -> isize {
        // SAFETY: This HWND belongs to the current thread. Callers keep every
        // message-specific input/output buffer alive until SendMessageW returns.
        unsafe { SendMessageW(self.window, message, Some(WPARAM(word)), Some(LPARAM(parameter))).0 }
    }
}

impl Drop for NativeControl {
    fn drop(&mut self) {
        // SAFETY: Drop runs on the creating thread; DLL and OLE outlive this call.
        let _ = unsafe { DestroyWindow(self.window) };
    }
}

struct FontFaces {
    system: LOGFONTW,
    fixed: LOGFONTW,
}

impl FontFaces {
    fn read() -> Result<Self, String> {
        let mut metrics = NONCLIENTMETRICSW {
            cbSize: size_of::<NONCLIENTMETRICSW>() as u32, ..Default::default()
        };
        // SAFETY: The documented structure size and writable structure agree.
        unsafe {
            SystemParametersInfoW(
                SPI_GETNONCLIENTMETRICS, metrics.cbSize,
                Some((&mut metrics as *mut NONCLIENTMETRICSW).cast()),
                SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0),
            )
        }.map_err(|error| format!("Cannot read the Windows system font: {error}"))?;
        let mut fixed = LOGFONTW::default();
        // SAFETY: The stock fixed-pitch font is borrowed, not deleted. GetObjectW
        // writes exactly a LOGFONTW; no font installation or UI is performed.
        let copied = unsafe {
            GetObjectW(
                GetStockObject(ANSI_FIXED_FONT), size_of::<LOGFONTW>() as i32,
                Some((&mut fixed as *mut LOGFONTW).cast()),
            )
        };
        if copied != size_of::<LOGFONTW>() as i32 || fixed.lfFaceName[0] == 0 {
            return Err("Cannot read the Windows fixed-pitch font.".into());
        }
        Ok(Self { system: metrics.lfMessageFont, fixed })
    }
}
