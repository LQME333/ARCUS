import { runtime, Runtime } from '../common/Runtime';
import { Peer } from '../model/Protocol';
import { confirmDeviceDeletion } from '../common/DeviceActions';

@Entry
@Component
struct RemoteTransfer {
  private service?: Runtime;
  @State private address: string = '';
  @State private keyText: string = '';
  @State private enrolled: boolean = false;
  @State private code: string = '';
  @State private expires: number = 0;
  @State private now: number = Date.now();
  @State private problem: string = '';
  @State private busy: boolean = false;
  @State private peers: Peer[] = [];
  @State private renamingId: string = '';
  @State private newName: string = '';
  private timer: number = -1;
  aboutToAppear(): void {
    this.service=runtime();this.address=this.service?.web.base ?? '';this.enrolled=this.service?.web.enrolled ?? false;
    this.timer=setInterval((): void => {this.now=Date.now();this.peers=this.service?.web.peers ?? [];},1000);
  }
  aboutToDisappear(): void {clearInterval(this.timer);}
  private async generate(): Promise<void> {
    if(!this.service||this.busy){return;}
    this.busy=true;
    try {
      if(!this.enrolled){await this.service.enrollWeb(this.address.trim(),this.keyText.trim());this.enrolled=true;this.keyText='';}
      const ticket=await this.service.web.issue();
      this.code=ticket.code;this.expires=ticket.expires;this.now=Date.now();this.problem='';
    }catch(e){this.problem=(e as Error).message;}finally{this.busy=false;}
  }
  private async remove(id: string): Promise<void> {
    const removed = await this.service?.deleteDevice(id);
    this.problem = removed ? '' : (this.service?.string('device_delete_failed') ?? '');
    this.peers = this.service?.web.peers ?? [];
  }
  private async rename(id: string): Promise<void> {
    const renamed = await this.service?.renameWebDevice(id, this.newName);
    if (renamed) { this.renamingId = ''; this.problem = ''; }
    else { this.problem = this.service?.string('device_rename_failed') ?? ''; }
    this.peers = this.service?.web.peers ?? [];
  }
  build(){
    Column({space:14}){
      Row(){Button('‹ 返回').buttonStyle(ButtonStyleMode.TEXTUAL).onClick((): void => { this.getUIContext().getRouter().back(); })
        Text('配对网页版').fontSize(22).fontWeight(FontWeight.Bold)}
      if(!this.enrolled){
        TextInput({text:this.address,placeholder:'独立站 HTTPS 地址'}).onChange((s:string):void=>{this.address=s;})
        TextInput({text:this.keyText,placeholder:'一次性设备注册凭据'}).type(InputType.Password).onChange((s:string):void=>{this.keyText=s;})
      }else{Text(this.address)}
      Button(this.busy ? '正在生成…' : (this.code ? '换一个码' : '显示配对码')).enabled(!this.busy).onClick(():void=>{void this.generate();})
      if(this.code){Text(this.now<this.expires?this.code:'配对码已过期').fontSize(32)
        Text('在网页输入，5 分钟内有效，仅可使用一次。').fontSize(14)}
      ForEach(this.peers,(p:Peer)=>{
        Column({space:6}){
          Row({space:8}){
            Text(p.info.alias).layoutWeight(1)
            Button($r('app.string.device_rename')).buttonStyle(ButtonStyleMode.TEXTUAL).onClick(():void=>{
              this.renamingId=this.renamingId===p.info.fingerprint?'':p.info.fingerprint;this.newName=p.info.alias;})
            Button($r('app.string.device_delete')).buttonStyle(ButtonStyleMode.TEXTUAL).fontColor('#C43652').onClick(():void=>{
              confirmDeviceDeletion(this.getUIContext(),true,():void=>{void this.remove(p.info.fingerprint);});})
          }
          if(this.renamingId===p.info.fingerprint){
            Row({space:8}){
              TextInput({text:this.newName,placeholder:$r('app.string.device_name')}).maxLength(64)
                .onChange((s:string):void=>{this.newName=s;}).layoutWeight(1)
              Button($r('app.string.settings_save')).onClick(():void=>{void this.rename(p.info.fingerprint);})
            }
          }
        }
      },(p:Peer):string=>p.info.fingerprint+':'+p.info.alias)
      Text(this.problem)
    }.padding(20).width('100%').height('100%').backgroundColor($r('app.color.screen_top'))
  }
}
