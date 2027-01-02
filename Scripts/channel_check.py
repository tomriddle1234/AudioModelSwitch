"""Build an Infuse/VLC routing check from REW's stereo Speaker Cal WAV. No playback."""
import argparse
import math
from pathlib import Path
import subprocess
import tempfile
import numpy as np
from PIL import Image, ImageDraw, ImageFont

def build(wav, output, ffmpeg):
    speakers = ['L','R','C','LFE','Ls','Rs']
    names = ['Front left','Front right','Center','Subwoofer','Surround left','Surround right']
    order = [0,2,1,5,4]
    coords = [(760,197),(1120,197),(940,143),(793,330),(752,508),(1128,508)]
    base = [ffmpeg, '-hide_banner','-loglevel','error','-nostdin']
    data = subprocess.check_output(base + ['-i',wav,'-map','0:a:0','-t','2','-ar','48000',
        '-ac','1','-f','f32le','pipe:1'])
    x = np.frombuffer(data,'<f4').copy()
    if len(x)!=96000 or not .02 < np.sqrt(np.mean(x*x)) < .13:
        raise ValueError('Expected 2 s or more of REW Speaker Cal at −20 dBFS')
    x *= 10**(-15/20)
    rise = np.sin(np.linspace(0,math.pi/2,4800))**2
    x[:4800] *= rise
    x[-4800:] *= rise[::-1]
    wave = np.zeros((15*48000,6),'<f4')
    for n,k in enumerate(order):
        start = 144000*n+24000
        wave[start:start+len(x),k] = x
    assert not wave[:,3].any() and np.max(abs(wave)) < .12
    font = '/System/Library/Fonts/Avenir Next.ttc'
    def card(n):
        active = order[n]
        im = Image.new('RGB',(1280,720),'#0c1520')
        d = ImageDraw.Draw(im)
        mint,ink,muted = '#6FE0C4','#F1F4F9','#97ADBF'
        def label(pos, txt, size, color=ink, anchor='lm'):
            d.text(pos,txt,font=ImageFont.truetype(font,size),fill=color,anchor=anchor)
        label((68,69),'AMS   /   CHANNEL CHECK',25,mint)
        label((1210,69),f'0{n+1}    /    05',24,muted,'rm')
        label((65,275),speakers[active],170,mint)
        label((70,423),names[active],55)
        label((72,510),f'UMC1820     •     OUT  0{[1,2,7,8,5,6][active]}',23,muted)
        for i in range(5):
            d.rounded_rectangle((72+i*89,565,147+i*89,570),2,fill=mint if i==n else '#263849')
        d.ellipse((737,134,1143,540),outline='#263849',width=2)
        d.polygon([(940,299),(920,349),(940,339),(960,349)],fill=muted)
        for k,(u,v) in enumerate(coords):
            hot = k==active
            if hot:
                d.ellipse((u-55,v-55,u+55,v+55),fill='#193F42')
            d.ellipse((u-42,v-42,u+42,v+42),fill=mint if hot else '#192937')
            label((u,v),speakers[k],23, '#0c1520' if hot else muted,'mm')
        d.line((70,622,1210,622),fill='#263849',width=2)
        label((70,663),'48 kHz     /     ALAC     /     5.1',22,muted)
        label((1210,663),'REW Speaker Cal      •      LFE silent',22,muted,'rm')
        return im
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp)/'sequence.f32'
        wave.tofile(src)
        for i in range(5):
            card(i).save(Path(tmp)/f'{i}.png')
        subprocess.run(base+['-framerate','1/3','-i',str(Path(tmp)/'%d.png'),'-f','f32le',
            '-ar','48000','-ac','6','-channel_layout','5.1','-i',str(src),'-r','24',
            '-c:v','libx264','-pix_fmt','yuv420p','-crf','15','-c:a','alac',
            '-movflags','+faststart','-n',output],check=True)
        buf = subprocess.check_output(base+['-i',output,'-map','0:a:0','-f','f32le','pipe:1'])
        np.testing.assert_allclose(np.frombuffer(buf,'<f4').reshape(-1,6),wave,atol=1.3e-7)
        print('Verified five isolated channels and silent LFE in decoded ALAC.')

if __name__=='__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('wav')
    parser.add_argument('output')
    parser.add_argument('--ffmpeg',default='ffmpeg')
    build(**vars(parser.parse_args()))
