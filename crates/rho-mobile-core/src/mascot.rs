//! Animated flat bot mascot rasterizer over upstream `bot-mascot-core` and
//! `bot-mascot-render` (`tiny-skia` flat 2D path alone, no GPU dependency).
//!
//! Face definitions come from open-bot-avatar (MIT, commit `e10afe4`),
//! bundled in `assets/faces/*.json`. Colors and pose mapping match rho-ui's
//! `bot_face.rs`.

use std::{fmt, sync::Mutex};

use bot_mascot_core::{
    Animator, AnimatorInput, AvatarState, PreparedAvatar, RenderOptions, StateInput,
};
use bot_mascot_render::paint_flat_frame;

use crate::{bot::BotFace, lock};

/// One rasterized mascot frame, in straight (unpremultiplied) RGBA8 bytes.
#[derive(Clone, Debug, PartialEq, Eq, uniffi::Record)]
pub struct MascotFrame {
    /// Pixel width.
    pub width: u32,
    /// Pixel height.
    pub height: u32,
    /// Straight RGBA8 pixels, row-major (`width * height * 4` bytes).
    pub rgba: Vec<u8>,
}

/// Holds one mascot [`Animator`] and the prepared avatar for the last face
/// rendered, so ticking at ~30 fps only re-parses a face when the face
/// changes.
#[derive(uniffi::Object)]
pub struct MascotAnimator {
    inner: Mutex<AnimatorInner>,
}

struct AnimatorInner {
    animator: Animator,
    cached: Option<(BotFace, PreparedAvatar, &'static str)>,
}

impl fmt::Debug for MascotAnimator {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.debug_struct("MascotAnimator").finish_non_exhaustive()
    }
}

#[uniffi::export]
impl MascotAnimator {
    /// Creates an animator at rest.
    #[uniffi::constructor]
    pub fn new() -> Self {
        Self {
            inner: Mutex::new(AnimatorInner {
                animator: Animator::new(),
                cached: None,
            }),
        }
    }

    /// Steps the animator to `elapsed_secs` and paints `face` into a square
    /// `pixel_side` x `pixel_side` straight-RGBA8 frame.
    #[expect(
        clippy::fn_params_excessive_bools,
        reason = "UniFFI method mirrors the two independent pose flags: typing and reduced_motion"
    )]
    pub fn frame(
        &self,
        face: BotFace,
        elapsed_secs: f64,
        typing: bool,
        pixel_side: u32,
        reduced_motion: bool,
    ) -> MascotFrame {
        let side = pixel_side.clamp(1, 512);
        let mut inner = lock(&self.inner);
        let AnimatorInner { animator, cached } = &mut *inner;
        if cached.as_ref().is_some_and(|(f, _, _)| *f != face) {
            *cached = None;
        }
        let (_, avatar, color) = cached.get_or_insert_with(|| {
            let (avatar, color) = prepare(face);
            (face, avatar, color)
        });
        render_pose(
            animator,
            avatar,
            color,
            face,
            elapsed_secs,
            typing,
            side,
            reduced_motion,
        )
    }
}

impl Default for MascotAnimator {
    fn default() -> Self {
        Self::new()
    }
}

/// Renders a single still frame of `face` at `pixel_side` x `pixel_side`
/// straight RGBA8, for static icons such as the face picker.
#[uniffi::export]
pub fn bot_face_still(face: BotFace, pixel_side: u32) -> MascotFrame {
    let side = pixel_side.clamp(1, 512);
    let (avatar, color) = prepare(face);
    let mut animator = Animator::new();
    render_pose(&mut animator, &avatar, color, face, 0.0, true, side, true)
}

fn face_spec(face: BotFace) -> (&'static str, &'static str) {
    match face {
        BotFace::Chat => (include_str!("../assets/faces/chat.json"), "#8b5cf6"),
        BotFace::Cat => (include_str!("../assets/faces/cat.json"), "#f8a01c"),
        BotFace::Bunny => (include_str!("../assets/faces/bunny.json"), "#ec4899"),
        BotFace::Cloud => (include_str!("../assets/faces/cloud.json"), "#14b3a5"),
        BotFace::Shield => (include_str!("../assets/faces/shield.json"), "#1f7cf2"),
        BotFace::Sprout => (include_str!("../assets/faces/sprout.json"), "#1fbf68"),
    }
}

fn prepare(face: BotFace) -> (PreparedAvatar, &'static str) {
    let (source, color) = face_spec(face);
    let def = serde_json::from_str(source).expect("bundled open-bot-avatar face JSON");
    (
        PreparedAvatar::new(&def, None).expect("valid bundled face definition"),
        color,
    )
}

#[expect(
    clippy::too_many_arguments,
    reason = "internal helper taking the split mutable fields of AnimatorInner"
)]
#[expect(
    clippy::fn_params_excessive_bools,
    reason = "typing and reduced_motion are independent pose inputs"
)]
fn render_pose(
    animator: &mut Animator,
    avatar: &PreparedAvatar,
    color: &'static str,
    face: BotFace,
    elapsed_secs: f64,
    typing: bool,
    side: u32,
    reduced_motion: bool,
) -> MascotFrame {
    let time = if elapsed_secs.is_finite() && elapsed_secs >= 0.0 {
        elapsed_secs
    } else {
        0.0
    };
    let state = Some(StateInput::BuiltIn(if typing {
        AvatarState::Idle
    } else {
        AvatarState::Working
    }));
    let step = animator.step(&AnimatorInput {
        now: 1000.0 * time,
        state: state.clone(),
        mood: None,
        motion: None,
        target: typing.then_some([1.0, 0.1]),
        hold: false,
        reduced_motion,
    });
    let eye_color = if face == BotFace::Cat {
        "#1c1d21"
    } else {
        "#ffffff"
    };
    let frame = avatar.frame(&RenderOptions {
        time: Some(time),
        state,
        state_age: Some(step.state_age),
        gaze: step.gaze,
        reduced_motion,
        motion_blend: step.motion_blend,
        color: Some(color.into()),
        eye_color: Some(eye_color.into()),
        ..RenderOptions::default()
    });
    let pixmap = paint_flat_frame(&frame, side, side, 0.0, 0.0, 100.0);
    // tiny-skia outputs premultiplied RGBA8; convert to straight RGBA8.
    let mut rgba = Vec::with_capacity(pixmap.data().len());
    for pixel in pixmap.pixels() {
        let c = pixel.demultiply();
        rgba.extend_from_slice(&[c.red(), c.green(), c.blue(), c.alpha()]);
    }
    MascotFrame {
        width: side,
        height: side,
        rgba,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const ALL_FACES: [BotFace; 6] = [
        BotFace::Chat,
        BotFace::Cat,
        BotFace::Bunny,
        BotFace::Cloud,
        BotFace::Shield,
        BotFace::Sprout,
    ];

    #[test]
    fn every_bot_face_renders_opaque_pixels() {
        let animator = MascotAnimator::new();
        for face in ALL_FACES {
            for (typing, reduced) in [(false, false), (true, false), (false, true)] {
                let frame = animator.frame(face, 0.25, typing, 32, reduced);
                assert_eq!(frame.width, 32);
                assert_eq!(frame.height, 32);
                assert_eq!(frame.rgba.len(), 32 * 32 * 4);
                assert!(
                    frame.rgba.as_chunks::<4>().0.iter().any(|px| px[3] == 255),
                    "{face:?} typing={typing} reduced={reduced} produced no opaque pixels"
                );
            }
            let still = bot_face_still(face, 40);
            assert_eq!(still.rgba.len(), 40 * 40 * 4);
            assert!(
                still.rgba.as_chunks::<4>().0.iter().any(|px| px[3] == 255),
                "{face:?} still produced no opaque pixels"
            );
        }
    }
}
