/**
 * Design tokens for the panel UI.
 *
 * Every colour is a *resource* (`app.color.dsh_*`) with a `dark` counterpart, so the
 * whole app follows the system colour mode without any page-level branching: the
 * resources resolve to the active qualifier and ArkUI re-renders on a mode change.
 */
export class Theme {
  static readonly brand: ResourceColor = $r('app.color.dsh_brand');
  static readonly brandSoft: ResourceColor = $r('app.color.dsh_brand_soft');

  static readonly bg: ResourceColor = $r('app.color.dsh_bg');
  static readonly bgTop: ResourceColor = $r('app.color.dsh_bg_top');
  static readonly bgMid: ResourceColor = $r('app.color.dsh_bg_mid');
  static readonly bgBottom: ResourceColor = $r('app.color.dsh_bg_bot');
  static readonly card: ResourceColor = $r('app.color.dsh_card');
  static readonly cardAlt: ResourceColor = $r('app.color.dsh_card_alt');
  static readonly glass: ResourceColor = $r('app.color.dsh_glass');
  static readonly glassStrong: ResourceColor = $r('app.color.dsh_glass_strong');
  static readonly scrim: ResourceColor = $r('app.color.dsh_scrim');
  static readonly handleBg: ResourceColor = $r('app.color.dsh_handle_bg');

  static readonly textPrimary: ResourceColor = $r('app.color.dsh_text_primary');
  static readonly textSecondary: ResourceColor = $r('app.color.dsh_text_secondary');
  static readonly textTertiary: ResourceColor = $r('app.color.dsh_text_tertiary');
  static readonly textOnBrand: ResourceColor = $r('app.color.dsh_text_on_brand');
  static readonly textOnBrandDim: ResourceColor = $r('app.color.dsh_text_on_brand_dim');

  static readonly success: ResourceColor = $r('app.color.dsh_success');
  static readonly successSoft: ResourceColor = $r('app.color.dsh_success_soft');
  static readonly warning: ResourceColor = $r('app.color.dsh_warning');
  static readonly warningSoft: ResourceColor = $r('app.color.dsh_warning_soft');
  static readonly danger: ResourceColor = $r('app.color.dsh_danger');
  static readonly dangerSoft: ResourceColor = $r('app.color.dsh_danger_soft');

  static readonly divider: ResourceColor = $r('app.color.dsh_divider');
  static readonly border: ResourceColor = $r('app.color.dsh_border');

  static readonly heroFrom: ResourceColor = $r('app.color.dsh_hero_from');
  static readonly heroTo: ResourceColor = $r('app.color.dsh_hero_to');
  static readonly pillOnBrand: ResourceColor = $r('app.color.dsh_pill_on_brand');
  static readonly iconGhost: ResourceColor = $r('app.color.dsh_icon_ghost');

  static readonly radiusCard: number = 16;
  static readonly radiusPill: number = 20;
  static readonly gap: number = 12;
  static readonly pagePadding: number = 16;
}
