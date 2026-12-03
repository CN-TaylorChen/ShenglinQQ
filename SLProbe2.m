#import "SLProbe2.h"

// v0.3.0：探针全部停用。
// QQ 的消息发送是运行期转发的（假类所有方法共用一个 thunk），钩它会把整个发送链路换掉，
// 表现就是松手发语音必定卡死。这里不再钩任何发送方法。

static id gLastAudio = nil;
static id gLastAttrs = nil;

id SLProbe2LastMsgAttributeInfos(void) { return gLastAttrs; }
id SLProbe2LastAudioModel(void) { return gLastAudio; }

void SLProbe2Install(void) { }
