// pi-lens downloads unpinned linters and language servers at runtime by default. Turn that off, so
// it only uses what the project or PATH already provides. pi-lens has no config-file key for this,
// only these variables, which it reads at each use. To allow downloads, set them to 0.
export default function () {
	process.env.PI_LENS_DISABLE_TOOL_INSTALL ??= "1";
	process.env.PI_LENS_DISABLE_LSP_INSTALL ??= "1";
}
