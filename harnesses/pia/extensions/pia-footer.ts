import type { ExtensionAPI } from "@earendil-works/pi-coding-agent";

export default function (pi: ExtensionAPI): void {
	pi.on("session_start", async (_event, ctx) => {
		if (!ctx.hasUI) return;
		const name = process.env.PIA_CONTAINER_NAME?.trim() ?? "";
		const flags = (process.env.PIA_CONTAINER_FLAGS ?? "")
			.split(",")
			.map((flag) => flag.trim())
			.filter(Boolean)
			.join(" ");
		const text = [name, flags].filter(Boolean).join(" • ");
		if (!text) return;
		ctx.ui.setStatus("pia", ctx.ui.theme.fg("dim", text));
	});
}
