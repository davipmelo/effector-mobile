//! Engine checks on the Mac (Metal), without the iOS app:
//!   effector-test --lint
//!   effector-test --render-test <image> <outdir> [effect[:k=v,...][+effect...] | presets[=Category]] [--full] [--check-neutral]
//!   effector-test --fuzz [n]
//!   effector-test --dump-params | --list-looks | --slider-audit

use effector_core::rendertest;

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let has = |f: &str| args.iter().any(|a| a == f);
    if has("--lint") {
        rendertest::lint();
    } else if has("--render-test") {
        rendertest::run(&args);
    } else if has("--fuzz") {
        rendertest::fuzz(&args);
    } else if has("--dump-params") {
        rendertest::dump_params();
    } else if has("--list-looks") {
        rendertest::list_looks();
    } else if has("--slider-audit") {
        rendertest::slider_audit();
    } else {
        println!("usage: effector-test --lint | --render-test <image> <outdir> [specs…] | --fuzz [n] | --dump-params | --list-looks | --slider-audit");
    }
}
