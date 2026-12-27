fn main() {
    #[cfg(target_os = "macos")]
    {
        println!("cargo:rerun-if-changed=csrc/sockets_macos.c");
        cc::Build::new()
            .file("csrc/sockets_macos.c")
            .compile("dockwatch_sockets_macos");
        println!("cargo:rustc-link-lib=proc");
    }
}
