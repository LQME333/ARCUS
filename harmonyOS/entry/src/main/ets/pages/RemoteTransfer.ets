import { runtime, Runtime } from '../common/Runtime';
import { WEB_SERVICE } from '../common/WebConnection';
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
    this.timer=setInterval((): void => {this.now=Date.now();this.peers=this.service?.web.peers ?? [];this.enrolled=this.service?.web.enrolled ?? false;},1000);
  }
  aboutToDisappear(): void {clearInterval(this.timer);}
  private async generate(): Promise<void> {
    if(!this.service||this.busy){return;}
    this.busy=true;
    try {
      if(!this.enrolled){await this.service.enrollWeb(WEB_SERVICE,this.keyText.trim());this.address=WEB_SERVICE;this.enrolled=true;this.keyText='';}
      const ticket=await this.service.web.issue();
      this.code=ticket.code;this.expires=ticket.expires;this.now=Date.now();this.problem='';
    }catch(e){
      this.problem=this.explain(e as Error);
      // No longer registered: show the code field again, as on the first time.
      this.enrolled=this.service.web.enrolled;
    }finally{this.busy=false;}
  }
  private explain(e: Error): string {
    // Anything else (for example an unreadable reply) is shown as a server problem, not as a raw error text.
    return this.service?.string(e.message.startsWith('web_err_') ? e.message : 'web_err_server') ?? '';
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
    Scroll(){
    Column({space:14}){
      Row(){Button($r('app.string.settings_back')).buttonStyle(ButtonStyleMode.TEXTUAL).fontColor($r('app.color.accent')).onClick((): void => { this.getUIContext().getRouter().back(); })
        Text($r('app.string.web_pair_title')).fontSize(22).fontWeight(FontWeight.Bold).fontColor($r('app.color.ink'))}
      if(!this.enrolled){
        Text($r('app.string.web_pair_join_hint')).fontSize(14).fontColor($r('app.color.muted'))
        TextInput({text:this.keyText,placeholder:$r('app.string.web_pair_ticket')}).type(InputType.Number).maxLength(8).onChange((s:string):void=>{this.keyText=s;})
      }else{Text($r('app.string.web_pair_step')).fontSize(14).fontColor($r('app.color.muted'))
        Text(this.address).fontFamily('monospace').copyOption(CopyOptions.LocalDevice)}
      Button(this.busy ? $r('app.string.web_pair_busy') : (this.code ? $r('app.string.web_pair_new') : $r('app.string.web_pair_show')), { type: ButtonType.Capsule })
        .fontColor(Color.White).backgroundColor(Color.Transparent).linearGradient({ angle: 135, colors: [['#FF8A3D', 0], ['#8B5CF6', 1]] }).opacity(this.busy ? 0.6 : 1).enabled(!this.busy).onClick(():void=>{void this.generate();})
      if(this.code && this.now<this.expires){
        // The QR code opens Arcus Web as …/#pair=<code>, which pairs the browser by itself.
        QRCode(this.address+'/#pair='+this.code).color(Color.Black).backgroundColor(Color.White).width(184).height(184)
          .padding(10).borderRadius(14).accessibilityLevel('no').alignSelf(ItemAlign.Center)
      }
      if(this.code){Text(this.now<this.expires?this.code:(this.service?.string('web_pair_expired') ?? '')).fontSize(32).fontColor($r('app.color.ink'))
        Text($r('app.string.web_pair_hint')).fontSize(14).fontColor($r('app.color.muted'))}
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
    }.padding(20).width('100%')
    // Scrolls when the QR code and many web devices do not fit (small or landscape windows).
    }.width('100%').height('100%').align(Alignment.Top).scrollBar(BarState.Auto).backgroundColor($r('app.color.screen_top'))
  }
}
