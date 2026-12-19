//! iOS has no `SCDynamicStore` (macOS-only), but `hickory-resolver` ->
//! `system-configuration` still references it, which breaks linking.
//! These stand-ins create a harmless empty object and report "no value",
//! so system DNS config reads simply find nothing.
use core_foundation_sys::base::{CFAllocatorRef, kCFAllocatorDefault};
use core_foundation_sys::dictionary::{
    CFDictionaryCreate, kCFTypeDictionaryKeyCallBacks,
    kCFTypeDictionaryValueCallBacks,
};
use core_foundation_sys::string::{
    CFStringCreateWithCString, kCFStringEncodingUTF8,
};
use std::ffi::c_void;

#[unsafe(no_mangle)]
pub static mut kSCDynamicStoreUseSessionKeys: *const c_void =
    std::ptr::null();

/// Must run before any DNS resolver is built.
pub fn init() {
    unsafe {
        let s = CFStringCreateWithCString(
            kCFAllocatorDefault,
            c"UseSessionKeys".as_ptr(),
            kCFStringEncodingUTF8,
        );
        kSCDynamicStoreUseSessionKeys = s as *const c_void;
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn SCDynamicStoreCreateWithOptions(
    _allocator: CFAllocatorRef,
    _name: *const c_void,
    _store_options: *const c_void,
    _callout: *const c_void,
    _context: *const c_void,
) -> *const c_void {
    unsafe {
        CFDictionaryCreate(
            kCFAllocatorDefault,
            std::ptr::null_mut(),
            std::ptr::null_mut(),
            0,
            &kCFTypeDictionaryKeyCallBacks,
            &kCFTypeDictionaryValueCallBacks,
        ) as *const c_void
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn SCDynamicStoreCopyValue(
    _store: *const c_void,
    _key: *const c_void,
) -> *const c_void {
    std::ptr::null()
}
