//! How long each turn the app watched took, kept on the device for
//! "Worked for". The daemon replays a session's turns without times, so
//! the client records each turn it watches end under its prompt's message
//! ID, which the daemon gives the prompt again when the session replays,
//! as rho-ui's desktop does (its `turn_times.rs`, in SQLite there).
//!
//! The times live in one text file the app names (in Application Support),
//! a line per turn, `<milliseconds>\t<message ID>`, appended as each turn
//! ends; a later line for an ID wins. It is read whole once, as the
//! client starts: at about 50 bytes a turn, 20,000 turns make 1 MB.

use std::{
    collections::HashMap,
    fs::{File, OpenOptions},
    io::Write,
    path::Path,
    sync::Mutex,
    time::Duration,
};

use crate::lock;

/// Turn times by their prompt's message ID, and the file they are kept in,
/// if any. Shared by every session the client follows; its lock is taken
/// last, under a machine's state lock, and nothing is taken under it.
#[derive(Debug, Default)]
pub(crate) struct TurnTimes(Mutex<Times>);

#[derive(Debug, Default)]
struct Times {
    by_prompt: HashMap<String, Duration>,
    /// Where new times go; `None` keeps them in memory alone, as when the
    /// file couldn't be opened.
    file: Option<File>,
    /// The file's last line has no line break yet, as after a write cut
    /// short: the next line starts on a line of its own.
    torn: bool,
}

impl TurnTimes {
    /// The times saved at `path`, which new ones are added to, making it
    /// and its folder if need be. A file that can't be read starts empty,
    /// and one that can't be written keeps new times for this run alone:
    /// only times are lost.
    pub(crate) fn at(path: &Path) -> Self {
        // A damaged byte loses its line alone.
        let bytes = std::fs::read(path).unwrap_or_default();
        let text = String::from_utf8_lossy(&bytes);
        let by_prompt = text
            .lines()
            .filter_map(|line| {
                let (ms, id) = line.split_once('\t')?;
                Some((id.to_owned(), Duration::from_millis(ms.parse().ok()?)))
            })
            .collect();
        if let Some(folder) = path.parent() {
            let _ = std::fs::create_dir_all(folder);
        }
        let file = OpenOptions::new().create(true).append(true).open(path).ok();
        Self(Mutex::new(Times {
            by_prompt,
            file,
            torn: !text.is_empty() && !text.ends_with('\n'),
        }))
    }

    /// How long the turn that `prompt` started took, if the app watched it.
    pub(crate) fn get(&self, prompt: &str) -> Option<Duration> {
        lock(&self.0).by_prompt.get(prompt).copied()
    }

    /// Records that the turn `prompt` started took `took`. Best effort on
    /// disk: a lost write only loses one turn's time.
    pub(crate) fn record(&self, prompt: &str, took: Duration) {
        let mut times = lock(&self.0);
        times.by_prompt.insert(prompt.to_owned(), took);
        // An ID is one line; one that isn't is kept for this run alone.
        if prompt.contains(['\t', '\n', '\r']) {
            return;
        }
        let line = format!(
            "{}{}\t{prompt}\n",
            if times.torn { "\n" } else { "" },
            took.as_millis()
        );
        if let Some(file) = &mut times.file {
            // A write that failed may have written part of the line.
            times.torn = file.write_all(line.as_bytes()).is_err();
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_recorded_time_survives_a_restart() {
        let folder = tempfile::tempdir().expect("a temporary folder");
        let path = folder.path().join("Application Support/turn-times");
        let times = TurnTimes::at(&path);
        assert_eq!(times.get("m1"), None, "no file yet");
        times.record("m1", Duration::from_millis(38_400));
        times.record("m2", Duration::from_millis(900));
        times.record("m1", Duration::from_millis(1_200));
        assert_eq!(times.get("m1"), Some(Duration::from_millis(1_200)));

        let again = TurnTimes::at(&path);
        assert_eq!(
            again.get("m1"),
            Some(Duration::from_millis(1_200)),
            "the later line wins"
        );
        assert_eq!(again.get("m2"), Some(Duration::from_millis(900)));
        assert_eq!(again.get("m3"), None);
    }

    #[test]
    fn a_damaged_line_loses_only_itself() {
        let folder = tempfile::tempdir().expect("a temporary folder");
        let path = folder.path().join("turn-times");
        // The last line was cut short.
        std::fs::write(&path, "12\tm1\nnot a line\n\tm2\n34\tm3").expect("a file");
        let times = TurnTimes::at(&path);
        assert_eq!(times.get("m1"), Some(Duration::from_millis(12)));
        assert_eq!(times.get("m2"), None);
        assert_eq!(times.get("m3"), Some(Duration::from_millis(34)));

        times.record("m4", Duration::from_millis(56));
        let again = TurnTimes::at(&path);
        assert_eq!(again.get("m3"), Some(Duration::from_millis(34)));
        assert_eq!(
            again.get("m4"),
            Some(Duration::from_millis(56)),
            "a new line doesn't run on from the one cut short"
        );
    }
}
