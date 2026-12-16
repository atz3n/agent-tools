import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI): void {
	pi.on("session_start", async (_event, ctx) => {
		const name = process.env.PIA_CONTAINER_NAME?.trim();
		if (!name || !ctx.hasUI) return;
		ctx.ui.setStatus("pia", ctx.ui.theme.fg("dim", name));
	});
}
