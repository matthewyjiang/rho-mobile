// Linux renders the actual app at phone size for review.
import { open, test } from "nsh/test";

for (const colorScheme of ["light", "dark"] as const) {
  test(`phone ${colorScheme}`, async () => {
    const app = await open(".", {
      width: 393, height: 852, safeArea: { top: 59, bottom: 34 }, colorScheme,
    });
    const shot = (name: string) => app.screenshot(`shots/${colorScheme}-${name}.png`);
    await app.waitFor("text:/one-line change/");
    await shot("idle");
    await app.scroll("id:transcript", -852);
    await app.waitFor("id:work-summary");
    await app.press("id:work-summary");
    await app.waitFor("Done");
    await shot("work");
    await app.press("Done");
    await app.type("id:composer", "Check mixed case too.");
    await shot("send");
    await app.press("id:send");
    await app.waitFor("label:Stop");
    await shot("stop");
    await app.type("id:composer", "Keep the old behavior\nfor non-ASCII names.");
    await app.waitFor("label:Steer");
    await shot("steer");
  });
  test(`larger text ${colorScheme}`, async () => {
    const app = await open(".", {
      width: 393, height: 852, safeArea: { top: 59, bottom: 34 }, colorScheme, fontScale: 1.35,
    });
    await app.waitFor("text:/one-line change/");
    await app.screenshot(`shots/${colorScheme}-large.png`);
  });
}
