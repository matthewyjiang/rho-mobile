// Pictures of the transcript on a real platform, for review beside rho-ui's:
// `nsh test --target linux --headless` writes them to shots/.
import { open, test } from "nsh/test";

const SIZES = {
  // The desktop window's session column, and a phone.
  column: { width: 712, height: 900 },
  phone: { width: 390, height: 844 },
};

for (const [name, size] of Object.entries(SIZES)) {
  for (const colorScheme of ["dark", "light"] as const) {
    test(`${name} ${colorScheme}`, async () => {
      const app = await open(".", { ...size, colorScheme });
      await app.waitFor("id:work-summary");
      await app.press("id:work-summary");
      await app.screenshot(`shots/${name}-${colorScheme}.png`);
    });
  }
}
