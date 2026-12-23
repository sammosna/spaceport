import { showHUD } from "@raycast/api";
import { errorText, runDetached } from "./client";

export default async function Command() {
  try {
    await runDetached({ action: "previous" });
  } catch (error) {
    await showHUD(`⚠️ ${errorText(error)}`);
  }
}
