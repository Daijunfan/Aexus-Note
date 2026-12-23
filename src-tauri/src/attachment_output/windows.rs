//! Explorer selection and file-type artwork for an authorized managed file.
//! Both calls stay on a COM worker. No shell command or caller URL is parsed.

use std::{
    ffi::OsString,
    os::windows::ffi::{OsStrExt, OsStringExt},
    path::{Component, Path, PathBuf, Prefix},
    ptr,
};

use tauri::{AppHandle, WebviewWindow};
use windows::{
    core::{implement, Error, Result as WinResult, BOOL, HRESULT, PCWSTR},
    Win32::{
        Foundation::{
            DRAGDROP_S_CANCEL, DRAGDROP_S_DROP, DRAGDROP_S_USEDEFAULTCURSORS, E_ABORT, E_FAIL,
            E_INVALIDARG, RPC_E_CHANGED_MODE, SIZE, S_OK,
        },
        Graphics::{
            Gdi::{DeleteObject, HBITMAP, HPALETTE},
            Imaging::{
                CLSID_WICImagingFactory, GUID_ContainerFormatPng, GUID_WICPixelFormat32bppBGRA,
                IWICImagingFactory, WICBitmapEncoderNoCache, WICBitmapUsePremultipliedAlpha,
                WICConvertBitmapSource,
            },
        },
        System::{
            Com::{
                CoCreateInstance, CoInitializeEx, CoTaskMemFree, CoUninitialize, IDataObject,
                IStream, CLSCTX_INPROC_SERVER, COINIT_APARTMENTTHREADED, COINIT_DISABLE_OLE1DDE,
                STREAM_SEEK_END, STREAM_SEEK_SET,
            },
            Ole::{DoDragDrop, IDropSource, IDropSource_Impl, DROPEFFECT, DROPEFFECT_COPY},
            SystemServices::{MK_LBUTTON, MODIFIERKEYS_FLAGS},
        },
        UI::Shell::{
            Common::ITEMIDLIST, BHID_DataObject, IShellItem, IShellItemImageFactory,
            SHCreateItemFromParsingName, SHCreateMemStream, SHOpenFolderAndSelectItems,
            SHParseDisplayName, SIIGBF_ICONONLY,
        },
    },
};

use super::Reveal;

// AttachmentBrowserTile uses a 48-point file icon at 2x.
const ICON_PIXELS: i32 = 96;
const MAX_ICON_BYTES: u64 = 512 * 1024;

fn failed() -> Error {
    Error::from_hresult(E_FAIL)
}

struct Apartment;

impl Apartment {
    fn enter() -> WinResult<Self> {
        let flags = COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE;
        unsafe { CoInitializeEx(None, flags) }.ok()?;
        Ok(Self)
    }
}

impl Drop for Apartment {
    fn drop(&mut self) {
        // Balance S_OK and S_FALSE on the same worker.
        unsafe { CoUninitialize() };
    }
}

fn shell_name(path: &Path) -> WinResult<Vec<u16>> {
    if !path.is_absolute() || !path.is_file() {
        return Err(Error::from_hresult(E_INVALIDARG));
    }
    let mut name: Vec<u16> = path.as_os_str().encode_wide().collect();
    let Some(Component::Prefix(prefix)) = path.components().next() else {
        return Err(Error::from_hresult(E_INVALIDARG));
    };
    // Rust canonicalization can return verbatim paths. The Shell expects a
    // DOS or UNC name. Verify both spellings denote the very same live file.
    match prefix.kind() {
        Prefix::Disk(_) | Prefix::UNC(_, _) => {}
        Prefix::VerbatimDisk(_) => { name.drain(..4); }
        Prefix::VerbatimUNC(_, _) => { name.drain(2..8); }
        _ => return Err(Error::from_hresult(E_INVALIDARG)),
    }
    if name.contains(&0) || !same_file::is_same_file(path, OsString::from_wide(&name)).unwrap_or(false) {
        return Err(Error::from_hresult(E_INVALIDARG));
    }
    name.push(0);
    Ok(name)
}

async fn shell_call<T: Send + 'static>(
    path: PathBuf,
    operation: impl FnOnce(&[u16]) -> WinResult<T> + Send + 'static,
    action: &'static str,
) -> Result<T, String> {
    let result = tauri::async_runtime::spawn_blocking(move || {
        let invoke = move || {
            let name = shell_name(&path)?;
            operation(&name)
        };
        match Apartment::enter() {
            Ok(_apartment) => invoke(),
            // A worker inherited from another subsystem can already be MTA.
            // Never uninitialize its apartment or retry a selection after it ran.
            Err(error) if error.code() == RPC_E_CHANGED_MODE => {
                std::thread::Builder::new().name("aexus-shell".into()).spawn(move || {
                    let _apartment = Apartment::enter()?;
                    invoke()
                }).map_err(|_| failed())?.join().map_err(|_| failed())?
            }
            Err(error) => Err(error),
        }
    }).await.map_err(|_| format!("{action} failed on the Windows Shell worker."))?;
    // COM error descriptions may embed the path of a locked attachment.
    result.map_err(|error| format!("{action} failed (HRESULT 0x{:08X}).", error.code().0 as u32))
}

struct ItemId(*mut ITEMIDLIST);

impl Drop for ItemId {
    fn drop(&mut self) {
        if !self.0.is_null() {
            unsafe { CoTaskMemFree(Some(self.0.cast_const().cast())) };
        }
    }
}

fn select_file(app: &AppHandle, selection: &Reveal, name: &[u16]) -> WinResult<()> {
    let mut item = ItemId(ptr::null_mut());
    unsafe { SHParseDisplayName(PCWSTR(name.as_ptr()), None, &mut item.0, 0, None) }?;
    if item.0.is_null() { return Err(failed()); }
    // Parsing can wait on filesystem providers. Check again at the last
    // synchronous boundary before Explorer can expose the selection.
    let path = PathBuf::from(OsString::from_wide(&name[..name.len() - 1]));
    if selection.check(app, &path).is_err() {
        return Err(Error::from_hresult(E_ABORT));
    }
    // An empty child array selects the full item PIDL in its parent folder.
    unsafe { SHOpenFolderAndSelectItems(item.0, None, 0) }
}

struct Bitmap(HBITMAP);

impl Drop for Bitmap {
    fn drop(&mut self) {
        unsafe { let _ = DeleteObject(self.0.into()); }
    }
}

fn png_bytes(stream: &IStream) -> WinResult<Vec<u8>> {
    let mut size = 0;
    unsafe { stream.Seek(0, STREAM_SEEK_END, Some(&mut size)) }?;
    if !(8..=MAX_ICON_BYTES).contains(&size) { return Err(failed()); }
    let mut bytes = vec![0_u8; size as usize];
    let mut read = 0;
    unsafe {
        stream.Seek(0, STREAM_SEEK_SET, None)?;
        stream.Read(bytes.as_mut_ptr().cast(), size as u32, Some(&mut read)).ok()?;
    }
    if u64::from(read) != size || !bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err(failed());
    }
    Ok(bytes)
}

fn icon(name: PCWSTR) -> WinResult<Vec<u8>> {
    let item: IShellItemImageFactory = unsafe { SHCreateItemFromParsingName(name, None) }?;
    let size = SIZE { cx: ICON_PIXELS, cy: ICON_PIXELS };
    let handle = unsafe { item.GetImage(size, SIIGBF_ICONONLY) }?;
    if handle.is_invalid() { return Err(failed()); }
    let bitmap = Bitmap(handle);
    let factory: IWICImagingFactory = unsafe {
        CoCreateInstance(&CLSID_WICImagingFactory, None, CLSCTX_INPROC_SERVER)
    }?;
    // Preserve the Shell's antialiased edges. PNG stores straight alpha.
    let source = unsafe {
        factory.CreateBitmapFromHBITMAP(bitmap.0, HPALETTE::default(), WICBitmapUsePremultipliedAlpha)
    }?;
    let (mut width, mut height) = (0, 0);
    unsafe { source.GetSize(&mut width, &mut height) }?;
    let bounds = 1..=ICON_PIXELS as u32;
    if !bounds.contains(&width) || !bounds.contains(&height) { return Err(failed()); }
    let stream = unsafe { SHCreateMemStream(None) }.ok_or_else(failed)?;
    // Release the frame and encoder before rewinding their in-memory output.
    unsafe {
        let encoder = factory.CreateEncoder(&GUID_ContainerFormatPng, ptr::null())?;
        encoder.Initialize(&stream, WICBitmapEncoderNoCache)?;
        let (mut frame, mut options) = (None, None);
        encoder.CreateNewFrame(&mut frame, &mut options)?;
        let frame = frame.ok_or_else(failed)?;
        frame.Initialize(options.as_ref())?;
        frame.SetSize(width, height)?;
        let mut format = GUID_WICPixelFormat32bppBGRA;
        frame.SetPixelFormat(&mut format)?;
        let pixels = WICConvertBitmapSource(&format, &source)?;
        frame.WriteSource(&pixels, ptr::null())?;
        frame.Commit()?;
        encoder.Commit()?;
    }
    png_bytes(&stream)
}

#[implement(IDropSource)]
struct FileDropSource;

impl IDropSource_Impl for FileDropSource_Impl {
    fn QueryContinueDrag(&self, escape_pressed: BOOL, key_state: MODIFIERKEYS_FLAGS) -> HRESULT {
        if escape_pressed.as_bool() {
            return DRAGDROP_S_CANCEL;
        }
        if (key_state & MK_LBUTTON).0 == 0 {
            return DRAGDROP_S_DROP;
        }
        S_OK
    }

    fn GiveFeedback(&self, _effect: DROPEFFECT) -> HRESULT {
        DRAGDROP_S_USEDEFAULTCURSORS
    }
}

pub(super) async fn start_drag(
    app: &AppHandle,
    _window: WebviewWindow,
    selection: Reveal,
) -> Result<(), String> {
    let handle = app.clone();
    let (sender, mut receiver) = tauri::async_runtime::channel(1);
    app.run_on_main_thread(move || {
        let result = (|| -> Result<(), String> {
            let name = shell_name(&selection.path)
                .map_err(|error| format!("Invalid attachment path for dragging (0x{:08X}).", error.code().0 as u32))?;
            let path = PathBuf::from(OsString::from_wide(&name[..name.len() - 1]));
            selection.check(&handle, &path)?;
            let item: IShellItem = unsafe { SHCreateItemFromParsingName(PCWSTR(name.as_ptr()), None) }
                .map_err(|error| format!("Cannot resolve shell item for drag (0x{:08X}).", error.code().0 as u32))?;
            let data_object: IDataObject = unsafe { item.BindToHandler(None, &BHID_DataObject) }
                .map_err(|error| format!("Cannot bind shell data object for drag (0x{:08X}).", error.code().0 as u32))?;
            let drop_source: IDropSource = FileDropSource.into();
            let mut effect = DROPEFFECT::default();
            let hr = unsafe { DoDragDrop(&data_object, &drop_source, DROPEFFECT_COPY, &mut effect) };
            if hr.is_err() {
                return Err(format!("Native file drag failed (0x{:08X}).", hr.0 as u32));
            }
            Ok(())
        })();
        let _ = sender.try_send(result);
    }).map_err(|error| format!("Cannot schedule native file drag: {error}"))?;
    receiver.recv().await.ok_or_else(|| "Native file drag was interrupted.".to_owned())?
}

pub(super) async fn reveal(app: &AppHandle, selection: Reveal) -> Result<(), String> {
    let handle = app.clone();
    shell_call(selection.path.clone(), move |name| select_file(&handle, &selection, name),
        "Reveal in Explorer").await
}

pub(super) async fn file_icon(_app: &AppHandle, path: PathBuf) -> Result<Vec<u8>, String> {
    shell_call(path, |name| icon(PCWSTR(name.as_ptr())), "Reading the attachment icon").await
}
