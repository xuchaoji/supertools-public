/** DSH 0.2.2-rc.5 public DOM hooks. No editor listeners, draft copies, message
 * observers or scroll handlers. Let DSH own its Lexical document, attachments,
 * submission lifecycle and origin/session-scoped conversation store. */
const MOBILE_CSS: string = `
@media (max-width: 760px), (pointer: coarse) and (max-height: 520px) {
  [data-conversation-content] [data-conversation-scroll] {
    --dsh-composer-side-clearance: 8px;
  }
  [data-composer-card] [data-input-scroll] {
    --dsh-composer-text-max-height: clamp(72px, 28vh, 196px);
    overscroll-behavior-y: contain;
  }
  @supports (height: 1dvh) {
    [data-composer-card] [data-input-scroll] {
      --dsh-composer-text-max-height: clamp(72px, 28dvh, 196px);
    }
  }
  [data-chat-flow] [data-chat-history] > button {
    min-height: 44px;
    padding-inline: 18px;
  }
  [data-chat-flow] [data-message-bubble],
  [data-chat-flow] [data-chat-group-part="response"] p {
    overflow-wrap: anywhere;
  }
  [data-chat-flow] pre {
    max-inline-size: 100%;
    overflow-x: auto;
    overscroll-behavior-x: contain;
  }
}
@supports (content-visibility: auto) and (contain-intrinsic-block-size: auto 1lh) {
  [data-chat-flow] > [data-slot="conversation.chat.flow"] >
    [data-chat-flow-kind="assistant-step"][data-chat-group-part="response"]:not([data-turn-process-member]):nth-last-child(n+9)
    :is(p, pre):not(:empty):not(:focus-within) {
    content-visibility: auto;
    contain-intrinsic-block-size: auto 3lh;
  }
}
`;

/** Check both the origin and deployment prefix inside the evaluated document:
 * a navigation can race onPageEnd. Missing DSH selectors are harmless. */
export function mobileChatScript(home: string): string {
  return `(() => {
    const base = new URL(${JSON.stringify(home)});
    if (!/^https?:$/.test(base.protocol) || location.origin !== base.origin ||
        (location.pathname !== base.pathname && !location.pathname.startsWith(base.pathname.replace(/\\/$/, '') + '/')) ||
        !document.head || document.getElementById('dsh-panel-mobile')) return;
    const style = document.createElement('style');
    style.id = 'dsh-panel-mobile';
    style.textContent = ${JSON.stringify(MOBILE_CSS)};
    document.head.appendChild(style);
  })();`;
}
