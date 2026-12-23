import { Alert, closeMainWindow, confirmAlert, LaunchProps, showHUD } from "@raycast/api";
import { errorText, send, SpaceportError } from "./client";

export default async function Command(props: LaunchProps<{ arguments: { name?: string } }>) {
  const name = props.arguments.name?.trim() || undefined;
  try {
    await save(name, false);
  } catch (error) {
    if (!(error instanceof SpaceportError && error.code === "exists")) {
      await showHUD(`⚠️ ${errorText(error)}`);
      return;
    }
    const confirmed = await confirmAlert({
      title: `Sostituire «${name}»?`,
      message: "Esiste già un salvataggio con questo nome, collegato a un altro spazio.",
      primaryAction: { title: "Sostituisci", style: Alert.ActionStyle.Destructive }
    });
    if (!confirmed) return;
    try {
      await save(name, true);
    } catch (error) {
      await showHUD(`⚠️ ${errorText(error)}`);
    }
  }
}

async function save(name: string | undefined, overwrite: boolean) {
  const { message } = await send({ action: "save", name, overwrite });
  await closeMainWindow();
  await showHUD(`✓ Salvato «${message}»`);
}
