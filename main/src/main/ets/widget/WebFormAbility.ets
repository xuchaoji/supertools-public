import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit'
import { addWebCard, refreshWebCard, removeWebCard } from './WebMonitor'

export default class WebFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '')
    const dimension = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY])
    const size = dimension === formInfo.FormDimension.Dimension_2_4 ? 8 : 4
    return formBindingData.createFormBindingData(addWebCard(this.context, id, size))
  }

  onUpdateForm(formId: string): void {
    // 文件传输结束时由应用主动更新，系统定时回调只负责同步已有数据。
    refreshWebCard(this.context, formId)
  }

  onRemoveForm(formId: string): void {
    removeWebCard(this.context, formId)
  }
}
