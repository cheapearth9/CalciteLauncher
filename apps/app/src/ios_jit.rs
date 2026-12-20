//! Automatic JIT for the TrollStore / jailbreak build.
//!
//! That build ships a `trollstore_jit` marker next to the executable and is signed with
//! `com.apple.private.security.no-sandbox`. With that entitlement the app can spawn a copy of
//! itself that calls `PT_TRACE_ME`, then detach it, which makes the kernel mark this process
//! as debugged (JIT allowed). Same trick Amethyst uses. Normal sideloaded builds have no marker
//! and rely on StikDebug / SideStore instead.

use std::ffi::{c_char, c_int, c_void};
use std::ptr;

unsafe extern "C" {
    fn ptrace(request: c_int, pid: c_int, addr: *mut c_char, data: c_int) -> c_int;
    fn csops(pid: c_int, ops: u32, useraddr: *mut c_void, usersize: usize) -> c_int;
}

const PT_TRACE_ME: c_int = 0;
const PT_DETACH: c_int = 11;
const CS_OPS_STATUS: u32 = 0;
const CS_DEBUGGED: u32 = 0x1000_0000;

pub fn jit_enabled() -> bool {
    let mut flags: u32 = 0;
    unsafe {
        csops(0, CS_OPS_STATUS, (&mut flags) as *mut u32 as *mut c_void, 4);
    }
    flags & CS_DEBUGGED != 0
}

/// Returns true when this process is only the short-lived helper and must exit right away.
pub fn init() -> bool {
    if jit_enabled() {
        return false;
    }
    let Ok(exe) = std::env::current_exe() else { return false };
    let has_marker = exe
        .parent()
        .is_some_and(|dir| dir.join("trollstore_jit").exists());
    if !has_marker {
        return false;
    }

    let args: Vec<String> = std::env::args().collect();
    if args.len() == 2 && args[1].is_empty() {
        // helper child
        unsafe { ptrace(PT_TRACE_ME, 0, ptr::null_mut(), 0) };
        return true;
    }

    let Ok(path) = std::ffi::CString::new(exe.to_string_lossy().as_bytes()) else { return false };
    let empty = std::ffi::CString::new("").unwrap();
    let argv = [path.as_ptr() as *mut c_char, empty.as_ptr() as *mut c_char, ptr::null_mut()];
    let mut pid: libc::pid_t = 0;
    unsafe {
        let env = *libc::_NSGetEnviron();
        let rc = libc::posix_spawnp(
            &mut pid,
            path.as_ptr(),
            ptr::null(),
            ptr::null(),
            argv.as_ptr(),
            env as *const *mut c_char,
        );
        if rc == 0 {
            libc::waitpid(pid, ptr::null_mut(), libc::WUNTRACED);
            ptrace(PT_DETACH, pid, ptr::null_mut(), 0);
            libc::kill(pid, libc::SIGTERM);
            libc::wait(ptr::null_mut());
        }
    }
    false
}
