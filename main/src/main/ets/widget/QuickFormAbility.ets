import { Want } from '@kit.AbilityKit'
import { FormExtensionAbility, formBindingData, formInfo, formProvider } from '@kit.FormKit'
import { readCard, removeCard } from './QuickData'

export default class QuickFormAbility extends FormExtensionAbility {
  onAddForm(want: Want): formBindingData.FormBindingData {
    const id = String(want.parameters?.[formInfo.FormParam.IDENTITY_KEY] ?? '')
    const dimension = Number(want.parameters?.[formInfo.FormParam.DIMENSION_KEY])
    const size = dimension === formInfo.FormDimension.Dimension_2_4 ? 8 : 4
    return formBindingData.createFormBindingData(readCard(this.context, id, size))
  }

  onUpdateForm(formId: string): void {
    // 系统请求刷新时不再传入尺寸，由已保存的实例配置恢复。
    const data = formBindingData.createFormBindingData(readCard(this.context, formId, 0))
    formProvider.updateForm(formId, data).catch((error: Error) => {
      console.error(`QuickCard update failed: ${error.message}`)
    })
  }

  onRemoveForm(formId: string): void {
    removeCard(this.context, formId)
  }
}
