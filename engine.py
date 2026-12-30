import signal,re,sys,threading,queue,json,time
from pathlib import Path
root=Path.home()/'Library/Application Support/QwenDictation'
sys.path.insert(0,str(root))
import numpy as np
import sherpa_onnx as so
k=Path(__file__).parent/'kws'
def model(name): return str(next(k.glob(name+'*chunk-16-*.onnx' if name=='decoder' else name+'*chunk-16-*.int8.onnx')))
def detector(file='lumi.txt'):
    return so.KeywordSpotter(tokens=str(k/'tokens.txt'),encoder=model('encoder'),decoder=model('decoder'),joiner=model('joiner'),keywords_file=str(k/file),num_threads=1,keywords_score=2.45,keywords_threshold=0.10 if file=='stop.txt' else 0.09,max_active_paths=8)
def hit(kw,s,x):
    s.accept_waveform(16000,x)
    while kw.is_ready(s):
        kw.decode_stream(s)
        if result:=kw.get_result(s): return result
    return ''
def emit(kind,value=''):
    print(json.dumps([kind,value]),flush=True)
jobs=queue.Queue()
flushing=threading.Event()
halt=threading.Event()
manual=threading.Event()
command=re.compile(r'(?:^|[，。？！、,!?;；.\s]+)(?:o\.?\s?k(?:ay)?|done|结束|停下)[。？！,.!，?\s]*$',re.I)
def recognize():
    r=None; b=root/'model'; cached=None; result=''
    while True:
        try: a=jobs.get(timeout=45)
        except queue.Empty: r=None;continue
        if a is None: emit('end');flushing.clear();continue
        try:
            if r is None:
                r=so.OfflineRecognizer.from_qwen3_asr(conv_frontend=str(b/'conv_frontend.onnx'),encoder=str(b/'encoder.int8.onnx'),decoder=str(b/'decoder.int8.onnx'),tokenizer=str(b/'tokenizer'),num_threads=4,max_new_tokens=128,max_total_len=1024)
            if not len(a):
                cached=None;result='';continue
            audio,final=a
            if not final and not jobs.empty():
                emit('decoded');continue
            if audio is not cached:
                result=decode(r,audio);cached=audio
            if result:emit('text' if final else 'draft',result)
            elif final:emit('seal')
            if final:cached=None
            emit('decoded')
        except Exception:
            if a and a[1]:emit('seal')
            emit('error');emit('decoded')

def decode(r,a):
    s=r.create_stream();s.accept_waveform(16000,a);r.decode_stream(s)
    text=s.result.text.strip()
    m=command.search(text)
    if m:
        prefix=text[:m.start()].strip()
        if prefix and m.group()[0] in '。！？，,.!?':prefix+=m.group()[0]
        text=prefix;halt.set()
    return text

class Phrase:
    # Keep one revisable acoustic context. Shorten thinking pauses, not speech.
    def __init__(self):
        self.chunks=[];self.size=0;self.snapshot=None;self.last=0
    def add(self,a,age):
        self.chunks.append(a);self.size+=len(a);self.snapshot=None
        if self.size>=16000*13:self.send(True)
        elif self.last==0 or age-self.last>=38:self.send(False);self.last=age
    def send(self,final):
        if not self.chunks:return
        if self.snapshot is None:
            self.snapshot=np.pad(np.concatenate(self.chunks),(1600,4000))
        emit('decoding');jobs.put((self.snapshot,final))
        if final:self.__init__()

def timing():
    try:
        cfg=json.loads((root/'lumi-timing.json').read_text())
        pause=max(9,min(30,round(cfg['pause_ms']/20)))
        return pause,max(pause+8,min(200,round(cfg['final_ms']/20)))
    except (OSError,ValueError,KeyError,TypeError,OverflowError):return 13,55

def main():
    kw=detector(); ctrl=detector('stop.txt'); s=kw.create_stream(); rate=float(sys.argv[1]); size=round(rate/50)
    pos=np.arange(320)*rate/16000; idx=np.arange(size)
    threading.Thread(target=recognize,daemon=True).start()
    active=False; block=0; noise=.0007; age=0
    signal.signal(signal.SIGUSR1,lambda *_:manual.set())
    emit('ready')
    while True:
        raw=sys.stdin.buffer.read(size*4)
        if len(raw)!=size*4:return
        x=np.interp(pos,idx,np.frombuffer(raw,dtype='<f4')).astype('float32')
        rms=float(np.sqrt(np.mean(x*x)))
        if block and not manual.is_set(): block-=1;continue
        block=0
        if not active:
            if flushing.is_set():continue
            if manual.is_set() or hit(kw,s,x):
                manual.clear()
                halt.clear();active=True;heard=False;s=None;block=34;silence=voiced=age=0;history=[];frames=[];levels=[]
                pause,finish=timing();phrase=Phrase();emit('wake');jobs.put([])
            elif rms<noise*3:noise=max(.0003,noise*.99+rms*.01)
            continue
        age+=1;levels.append(rms)
        if len(levels)>100:levels.pop(0)
        if age%20==0:noise=max(.00035,min(.009,sorted(levels)[len(levels)//8]))
        if rms>max(.0016,noise*2.6):
            if not frames:frames=history;history=[]
            voiced+=1;silence=0
            if not heard and voiced>=4:
                heard=True;emit('speech')
        else:silence+=1
        if frames or voiced:frames.append(x)
        else:history=(history+[x])[-10:]
        if frames and (silence>=pause or (len(frames)>=100 and silence>=5) or len(frames)>=150):
            if voiced>=4 and not halt.is_set():
                a=np.concatenate(frames)
                padded=np.pad(a,(1600,4000))
                control=hit(ctrl,ctrl.create_stream(),padded) if len(a)<22000 else ''
                if control and voiced<48:halt.set()
                else:phrase.add(a[:-320*(silence-5)] if silence>5 else a,age)
            frames=[];voiced=0
        if manual.is_set() and voiced>=4 and frames:
            phrase.add(np.concatenate(frames),age)
        if silence>=finish:phrase.send(True)
        if manual.is_set() or halt.is_set() or silence>=500 or age>=15000:
            explicit = manual.is_set() or halt.is_set()
            manual.clear()
            phrase.send(True);flushing.set();active=False;s=kw.create_stream()
            if explicit:
                block=36  # Ignore playback and a short echo tail before wake detection resumes.
            emit('idle','explicit' if explicit else 'timeout');jobs.put(None)
if __name__=='__main__': main()
