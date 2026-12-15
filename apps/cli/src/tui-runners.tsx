import React from "react";
import { render } from "ink";
import type { SkillFlowApp } from "@skill-flow/query/runtime";
import { ConfigBootstrapApp } from "@skill-flow/tui/config-app.js";
import { FindApp } from "@skill-flow/tui/find-app.js";
import { AddFlowApp, type AddFlowExitResult } from "@skill-flow/tui/add-flow.js";

export async function runRenderedAddFlow(
  app: SkillFlowApp,
  request: {
    locator: string;
    path?: string;
    requestedSkills?: string[];
    requestedAgents?: string[];
    yes?: boolean;
    all?: boolean;
  },
): Promise<AddFlowExitResult> {
  return new Promise<AddFlowExitResult>((resolve) => {
    const instance = render(
      <AddFlowApp
        app={app}
        request={request}
        onExit={(result) => {
          resolve(result);
          instance.unmount();
        }}
      />,
    );
  });
}

export async function runRenderedFindFlow(app: SkillFlowApp, query: string): Promise<void> {
  const instance = render(<FindApp app={app} query={query} />);
  await instance.waitUntilExit();
}

export async function runRenderedConfigFlow(app: SkillFlowApp): Promise<void> {
  const instance = render(<ConfigBootstrapApp app={app} />);
  await instance.waitUntilExit();
}
