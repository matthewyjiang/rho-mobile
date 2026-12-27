//! Fictional sidebar, in display order. Titles double as session keys.

use State::{Age, Done, Failed, NeedsYou, Waiting, Working};

pub const MACHINES: &[&str] = &["laptop", "studio"];
pub const PROJECTS: &[&str] = &[
    ATLAS.name,
    SURVEY.name,
    TRAILS.name,
    ROUTES.name,
    TERRAIN.name,
];

pub const BOTS: &[(&str, bool)] = &[
    ("Pip", true),
    ("Mallow", false),
    ("Quill", true),
    ("Fern", false),
];

#[derive(Clone, Copy)]
pub enum Mark {
    Atlas,
    Trails,
    Initials(&'static str, u32, u32),
}

#[derive(Clone, Copy)]
pub struct Project {
    pub name: &'static str,
    pub machine: &'static str,
    pub mark: Mark,
}

const ATLAS: Project = Project {
    name: "atlas",
    machine: "laptop",
    mark: Mark::Atlas,
};
const TRAILS: Project = Project {
    name: "trails",
    machine: "laptop",
    mark: Mark::Trails,
};
const SURVEY: Project = Project {
    name: "survey",
    machine: "studio",
    mark: Mark::Initials("SY", 0x008d41, 0x69db97),
};
const ROUTES: Project = Project {
    name: "route-planner",
    machine: "studio",
    mark: Mark::Initials("RP", 0x008d41, 0x69db97),
};
const TERRAIN: Project = Project {
    name: "terrain-kit",
    machine: "laptop",
    mark: Mark::Initials("TK", 0xa16a13, 0xe7b970),
};

#[derive(Clone, Copy)]
pub enum State {
    Age(&'static str),
    Working,
    Waiting,
    NeedsYou,
    Failed,
    Done,
}

pub type Row = (&'static str, Project, State);

pub const LEADS: &[Row] = &[("Ship the offline field guide", ATLAS, Working)];
pub const SESSIONS: &[Row] = &[
    ("Publish the new trail maps", ATLAS, NeedsYou),
    ("Rebuild the elevation index", SURVEY, Failed),
    ("Export a route", TRAILS, Done),
    (
        "Fix the compass when the route crosses the international date line",
        ROUTES,
        Age("38m"),
    ),
    ("Keep the last zoom level", ATLAS, Age("46m")),
    ("Print the elevation legend", SURVEY, Age("1h")),
    ("Sort saved hikes by distance", TRAILS, Age("2h")),
    ("Restore the summer trail colors", ATLAS, Age("3h")),
    ("Find gaps in the ridge track", ROUTES, Age("5h")),
    ("Label trailheads on the overview map", TRAILS, Age("8h")),
];
pub const WORKING: &[Row] = &[
    ("Check the contour labels", TERRAIN, Waiting),
    ("Pack the offline tiles", ATLAS, Age("4m")),
];
pub const SNOOZED: &[Row] = &[("Add a trail key", TRAILS, Age("1d"))];
pub const SETTLED: &[Row] = &[
    ("Resample the summit data", TERRAIN, Age("1d")),
    ("Snap waypoints to the path", ROUTES, Age("1d")),
    ("Mark seasonal closures", TRAILS, Age("1d")),
    ("Split the northern survey", SURVEY, Age("1d")),
    ("Draw the glacier boundary", ATLAS, Age("2d")),
    ("Group nearby campsites", TRAILS, Age("2d")),
    ("Compare two ridge profiles", TERRAIN, Age("2d")),
    ("List the river crossings", ROUTES, Age("2d")),
    ("Hide duplicate place names", ATLAS, Age("3d")),
    ("Check the winter layer", SURVEY, Age("3d")),
    ("Use miles on printed maps", TRAILS, Age("3d")),
    ("Review the park boundary", SURVEY, Age("4d")),
    ("Trace the old railway", ATLAS, Age("4d")),
    ("Highlight steep climbs", TERRAIN, Age("4d")),
    ("Estimate daylight left", ROUTES, Age("5d")),
    ("Import the hut register", TRAILS, Age("5d")),
    ("Shade the valley floor", TERRAIN, Age("5d")),
    ("Update the map scale", ATLAS, Age("6d")),
    ("Cache the latest survey", SURVEY, Age("6d")),
    ("Show water stops", ROUTES, Age("6d")),
    ("Measure the coastal path", TRAILS, Age("1w")),
    ("Name the eastern passes", ATLAS, Age("1w")),
    ("Record the spring thaw", SURVEY, Age("1w")),
    ("Align the hillshade", TERRAIN, Age("1w")),
    ("Save alternate paths", ROUTES, Age("1w")),
];
