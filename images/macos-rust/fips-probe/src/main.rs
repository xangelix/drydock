//! Smoke-test binary: verifies the AWS-LC FIPS module built from source runs in
//! FIPS mode and produces a known SHA-256 digest.

use std::ffi::CStr;

fn main() {
    // SAFETY: returns a pointer to a static, NUL-terminated C string.
    let version = unsafe { CStr::from_ptr(aws_lc_fips_sys::awslc_version_string()) }
        .to_str()
        .expect("AWS-LC version string is ASCII");
    // SAFETY: reads the module's FIPS mode flag.
    let mode = unsafe { aws_lc_fips_sys::FIPS_mode() };
    assert_eq!(mode, 1, "AWS-LC module is not in FIPS mode");
    aws_lc_rs::try_fips_mode().expect("aws-lc-rs binds the FIPS module");
    let digest = aws_lc_rs::digest::digest(&aws_lc_rs::digest::SHA256, b"abc");
    let hex: String = digest.as_ref().iter().map(|byte| format!("{byte:02x}")).collect();
    assert_eq!(
        hex, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        "SHA-256 known answer"
    );
    println!("fips-probe: {version}, FIPS mode {mode}, SHA-256 known answer ok");
}
