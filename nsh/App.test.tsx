// Linux renders the actual app at phone size for review.
import { open, test } from "nsh/test";

for (const colorScheme of ["light", "dark"] as const) {
  test(`phone ${colorScheme}`, async () => {
    const app = await open(".", {
      width: 393, height: 852, safeArea: { top: 59, bottom: 34 }, colorScheme,
    });
    const shot = (name: string) => app.screenshot(`shots/${colorScheme}-${name}.png`);
    await app.waitFor("label:Pip");
    await shot("home");
    await app.press("label:New session");
    await app.waitFor("label:Coming later");
    await shot("later");
    await app.press("label:Dismiss");
    await app.scroll("id:home-list", 419);
    await shot("scrolled");
    await app.scroll("id:home-list", -419);
    await app.press("label:Search");
    await app.type("id:search-input", "route");
    await shot("search");
    await app.press("label:Filter");
    await app.waitFor("label:studio");
    await shot("sheet");
    await app.press("label:studio");
    await app.press("label:Cancel");
    await app.waitFor("label:Clear filter");
    await shot("filtered");
    await app.press("label:Clear filter");
    await app.press("label:Export a route");
    await app.waitFor("text:/one-line change/");
    await shot("session");
    await app.scroll("id:transcript", -852);
    await app.waitFor("id:work-summary");
    await app.press("id:work-summary");
    await app.waitFor("id:done");
    await shot("work");
    await app.press("id:done");
    await app.type("id:composer", "Check **mixed case** too.\nKeep the old behavior.\nAdd a test.");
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
    await app.waitFor("label:Pip");
    await app.screenshot(`shots/${colorScheme}-large.png`);
  });
}
