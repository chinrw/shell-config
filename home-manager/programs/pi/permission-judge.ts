import { getAgentDir, type ExtensionAPI } from "@earendil-works/pi-coding-agent";
import { complete } from "@earendil-works/pi-ai/compat";

export default async function permissionJudge(pi: ExtensionAPI) {
  // Pi installs npm packages under the agent directory, not beside this symlink's target.
  const { createClassifierExtension } = await import(
    `${getAgentDir()}/npm/node_modules/pi-permission-classifier/src/extension.ts`
  );
  createClassifierExtension(pi, {
    complete(model, context, options) {
      // CommandCode uses the OpenAI wire spelling for mandatory tool calls.
      const commandCode = model.api === "commandcode-custom" && model.provider === "commandcode";
      return complete(model, context, commandCode && options?.toolChoice === "any"
        ? { ...options, toolChoice: "required" }
        : options);
    },
  });
}
