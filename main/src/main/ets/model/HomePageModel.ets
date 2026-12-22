@ObservedV2
export class ToolCardItem {
  @Trace name: string | Resource = '';
  @Trace desc: string | Resource = '';
  @Trace icon: string | Resource = '';
  onClick: ToolClickAction = (event: ClickEvent) => {};
}

export type ToolClickAction = (event: ClickEvent) => void;

@ObservedV2
export class ToolCardModel {

}