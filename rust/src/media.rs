//! Bounded RFC 6184 / RFC 7798 non-interleaved receivers (no DONL). No media contents in logs.
use std::{collections::VecDeque, sync::{Arc, Mutex}};
use std::time::{Duration,Instant};
#[derive(Clone,Copy,Debug,Default,PartialEq,Eq)]
pub enum Codec { #[default] H264, H265 }
impl Codec {
    pub fn from_mime(mime:&str)->Option<Self> {
        if mime.eq_ignore_ascii_case("video/H264"){Some(Self::H264)}
        else if mime.eq_ignore_ascii_case("video/H265"){Some(Self::H265)}else{None}
    }
    pub fn demuxer(self)->&'static str {match self {Self::H264=>"h264",Self::H265=>"hevc"}}
}
pub struct AccessUnit {pub codec:Codec,pub data:Vec<u8>}
use crate::nal_policy::MAX_AU;
#[derive(Clone)]
pub struct Packet { pub seq: u16, pub timestamp: u32, pub marker: bool, pub payload: Vec<u8>, pub padding_only: bool }
#[derive(Default)]
pub struct Output { pub units: Vec<Vec<u8>>, pub pli: bool, pub timestamps: Vec<u32> }

const MAX_RTP_PAYLOAD: usize = 65_536;
const MAX_REORDER_PACKETS: usize = 128;
// Keep the old retained payload budget. The incoming packet can add at most
// MAX_RTP_PAYLOAD bytes before the buffer is drained or a gap is skipped.
const MAX_REORDER_BYTES: usize = 32 * MAX_RTP_PAYLOAD;
// Keep the original limit for bursts spanning many frame timestamps so they
// cannot crowd out the capture adapter's 64-frame orientation history.
const MAX_REORDER_FRAME_RUNS: usize = 32;
const REORDER_WAIT: Duration = Duration::from_millis(40);

struct PendingPacket {
    packet: Packet,
    arrival: Instant,
}

pub struct Receiver {
    codec: Codec,
    next: Option<u16>, pending: Vec<PendingPacket>, pending_bytes: usize, timestamp: Option<u32>,
    au: Vec<u8>, fragment: Option<u16>, damaged: bool, last_packet:Instant,
}
impl Default for Receiver {
    fn default() -> Self { Self { codec: Codec::H264, next: None, pending: Vec::new(), pending_bytes: 0, timestamp: None, au: Vec::new(), fragment: None, damaged: false, last_packet:Instant::now() } }
}
impl Receiver {
    pub fn new(codec:Codec)->Self {Self{codec,..Self::default()}}
    pub fn codec(&self)->Codec {self.codec}
    pub fn push(&mut self, p: Packet) -> Output {
        self.push_at(p, Instant::now())
    }
    fn push_at(&mut self, p: Packet, now: Instant) -> Output {
        let mut out = Output::default();
        self.expire_reorder_at(now, &mut out);
        if p.payload.len() > MAX_RTP_PAYLOAD {
            out.pli = true;
            return out;
        }
        let next = *self.next.get_or_insert(p.seq);
        if p.seq.wrapping_sub(next) >= 32768 || self.pending.iter().any(|q| q.packet.seq == p.seq) {
            return out;
        }
        self.last_packet = now;
        self.pending_bytes += p.payload.len();
        self.pending.push(PendingPacket { packet: p, arrival: now });
        self.drain(&mut out);
        while self.reorder_buffer_full() {
            self.skip_gap(&mut out);
        }
        out
    }
    fn reorder_buffer_full(&self) -> bool {
        // A run after the first starts at each change in arrival-order timestamp.
        self.pending.len() >= MAX_REORDER_PACKETS || self.pending_bytes >= MAX_REORDER_BYTES ||
            (self.pending.len() >= MAX_REORDER_FRAME_RUNS && self.pending.windows(2)
                .filter(|pair| pair[0].packet.timestamp != pair[1].packet.timestamp)
                .nth(MAX_REORDER_FRAME_RUNS - 2).is_some())
    }
    pub fn reorder_deadline(&self) -> Option<Instant> {
        self.pending.first().map(|p| p.arrival + REORDER_WAIT)
    }
    fn expire_reorder_at(&mut self, now: Instant, out: &mut Output) {
        // Pending packets stay in arrival order. Skipping one gap never renews
        // the wait for packets still buffered behind another gap.
        while self.reorder_deadline().is_some_and(|deadline| now >= deadline) {
            self.skip_gap(out);
        }
    }
    pub fn expire(&mut self) -> Output {
        self.expire_at(Instant::now())
    }
    fn expire_at(&mut self,now:Instant)->Output {
        let mut out=Output::default();
        self.expire_reorder_at(now, &mut out);
        if !self.au.is_empty() && now.duration_since(self.last_packet)>=Duration::from_millis(200) {
            self.au.clear();self.fragment=None;self.damaged=true;out.pli=true;
        }
        out
    }
    fn skip_gap(&mut self, out: &mut Output) {
        let next = self.next.unwrap();
        self.next = self.pending.iter().map(|p| p.packet.seq).min_by_key(|seq| seq.wrapping_sub(next));
        self.au.clear(); self.fragment = None; self.damaged = true; out.pli = true;
        self.drain(out);
    }
    fn drain(&mut self, out: &mut Output) {
        while let Some(i) = self.pending.iter().position(|p| Some(p.packet.seq) == self.next) {
            let p = self.pending.remove(i).packet;
            self.pending_bytes -= p.payload.len();
            self.next = Some(p.seq.wrapping_add(1));
            // A genuine RTP P-bit packet with no payload still consumes its real sequence number.
            if p.padding_only && p.payload.is_empty() { continue; }
            if self.timestamp != Some(p.timestamp) {
                // A timestamp transition without marker is an incomplete AU.
                if !self.au.is_empty() || self.fragment.is_some() { out.pli = true; }
                self.au.clear(); self.fragment = None; self.damaged = false; self.timestamp = Some(p.timestamp);
            }
            if !self.damaged && self.nal(&p.payload).is_err() { self.damaged = true; self.au.clear(); self.fragment = None; out.pli = true; }
            if p.marker {
                if self.fragment.is_some() { out.pli = true; self.damaged = true; }
                if !self.damaged && !self.au.is_empty() { out.timestamps.push(p.timestamp); out.units.push(std::mem::take(&mut self.au)); }
                self.au.clear(); self.fragment = None;
            }
        }
    }
    fn append(&mut self, bytes: &[u8]) -> Result<(), ()> {
        if self.au.len() + bytes.len() > MAX_AU { return Err(()) }
        self.au.extend_from_slice(bytes); Ok(())
    }
    fn nal(&mut self, p: &[u8]) -> Result<(), ()> {
        if self.codec==Codec::H265 {return self.hevc(p)}
        let h = *p.first().ok_or(())?;
        if h & 0x80 != 0 { return Err(()) }
        match h & 31 {
            1..=23 if self.fragment.is_none() => { self.append(&[0,0,0,1])?; self.append(p) }
            24 if self.fragment.is_none() => {
                let mut rest = &p[1..]; if rest.is_empty() { return Err(()) }
                while !rest.is_empty() {
                    if rest.len() < 2 { return Err(()) }
                    let n = u16::from_be_bytes([rest[0], rest[1]]) as usize; rest = &rest[2..];
                    if n == 0 || rest.len() < n || rest[0] & 0x80 != 0 || !(1..=23).contains(&(rest[0] & 31)) { return Err(()) }
                    self.append(&[0,0,0,1])?; self.append(&rest[..n])?; rest = &rest[n..];
                } Ok(())
            }
            28 if p.len() > 2 => {
                let f = p[1]; let kind = f & 31; let start = f & 128 != 0; let end = f & 64 != 0;
                if f & 32 != 0 || kind == 0 || kind > 23 || (start && end) { return Err(()) }
                let header = (h & 0xe0) | kind;
                if start {
                    if self.fragment.is_some() { return Err(()) }
                    self.append(&[0,0,0,1,header])?; self.fragment = Some(u16::from(header));
                } else if self.fragment != Some(u16::from(header)) { return Err(()) }
                self.append(&p[2..])?;
                if end { self.fragment = None; } Ok(())
            }
            _ => Err(()),
        }
    }
    fn hevc_header(p:&[u8])->Result<u16,()> {
        if p.len()<2 || p[0]&0x80!=0 || p[1]&7==0 {return Err(())}
        Ok(u16::from_be_bytes([p[0],p[1]]))
    }
    fn hevc(&mut self,p:&[u8])->Result<(),()> {
        Self::hevc_header(p)?;
        match (p[0]>>1)&63 {
            0..=47 if self.fragment.is_none()=>{self.append(&[0,0,0,1])?;self.append(p)},
            48 if self.fragment.is_none()=>{
                let mut rest=&p[2..];if rest.is_empty(){return Err(())}
                while !rest.is_empty() {
                    if rest.len()<2 {return Err(())}
                    let n=u16::from_be_bytes([rest[0],rest[1]]) as usize;rest=&rest[2..];
                    if n<2 || rest.len()<n {return Err(())}
                    Self::hevc_header(&rest[..n])?;
                    if (rest[0]>>1)&63>=48 {return Err(())}
                    self.append(&[0,0,0,1])?;self.append(&rest[..n])?;rest=&rest[n..];
                }Ok(())
            },
            49 if p.len()>3=>{
                let f=p[2];let kind=f&63;let start=f&128!=0;let end=f&64!=0;
                if kind>=48 || (start&&end){return Err(())}
                // RFC 7798 4.4.3: preserve LayerId and TID, replacing only FU's NAL type.
                let header=[(p[0]&0x81)|(kind<<1),p[1]];let key=u16::from_be_bytes(header);
                if start {
                    if self.fragment.is_some(){return Err(())}
                    self.append(&[0,0,0,1])?;self.append(&header)?;self.fragment=Some(key);
                }else if self.fragment!=Some(key){return Err(())}
                self.append(&p[3..])?;if end{self.fragment=None;}Ok(())
            },
            _=>Err(()),
        }
    }
}
/// Drop the oldest item on overflow; never block the RTP reader on a decoder/UI.
pub struct Latest<T>(Arc<Mutex<VecDeque<T>>>, usize);
impl<T> Clone for Latest<T> { fn clone(&self) -> Self { Self(self.0.clone(), self.1) } }
impl<T> Latest<T> {
    pub fn new(capacity: usize) -> Self { assert!(capacity > 0); Self(Arc::new(Mutex::new(VecDeque::new())), capacity) }
    pub fn push(&self, value: T) -> bool { let mut q = self.0.lock().unwrap(); let dropped = q.len() == self.1; if dropped { q.pop_front(); } q.push_back(value); dropped }
    pub fn pop(&self) -> Option<T> { self.0.lock().unwrap().pop_front() }
}
#[cfg(test)]
mod tests {
    use super::*;
    fn p(seq:u16, ts:u32, marker:bool, payload:&[u8])->Packet { Packet{seq,timestamp:ts,marker,payload:payload.into(),padding_only:false} }
    #[test] fn single_stap_and_boundary() {
        let mut r=Receiver::default();
        assert!(r.push(p(1,1,false,&[0x67,1])).units.is_empty());
        assert_eq!(r.push(p(2,1,true,&[24,0,2,0x68,2,0,2,0x65,3])).units[0],vec![0,0,0,1,0x67,1,0,0,0,1,0x68,2,0,0,0,1,0x65,3]);
        r.push(p(3,2,false,&[0x61,1]));
        let o=r.push(p(4,3,true,&[0x65,4])); assert!(o.pli); assert_eq!(o.units.len(),1);
    }
    #[test] fn fu_reorder_wrap_duplicate_and_loss() {
        let mut r=Receiver::default(); r.push(p(65535,1,false,&[0x7c,0x85,1]));
        assert!(r.push(p(1,1,true,&[0x7c,0x45,3])).units.is_empty());
        let o=r.push(p(0,1,false,&[0x7c,5,2])); assert_eq!(o.units[0],vec![0,0,0,1,0x65,1,2,3]);
        assert!(r.push(p(0,1,false,&[0x61])).units.is_empty());
        r.push(p(2,2,false,&[0x7c,0x85,1]));r.push(p(4,2,true,&[0x7c,0x45,3]));
        let o=r.expire_at(Instant::now()+Duration::from_millis(50));assert!(o.pli);assert!(o.units.is_empty());
        assert_eq!(r.push(p(5,3,true,&[0x65])).units.len(),1);
    }
    #[test] fn missing_tail_and_reorder_window_are_bounded() {
        let mut r = Receiver::default();
        let now = Instant::now();
        r.push_at(p(0, 1, false, &[0x7c, 0x85, 1]), now);
        assert!(!r.expire_at(now + Duration::from_millis(199)).pli);
        let later = now + Duration::from_millis(200);
        assert!(r.expire_at(later).pli);

        let last = 1 + MAX_REORDER_PACKETS as u16;
        for seq in 2..last {
            assert!(!r.push_at(p(seq, 1, false, &[0x61]), later).pli);
        }
        assert_eq!(r.pending.len(), MAX_REORDER_PACKETS - 1);
        assert!(r.push_at(p(last, 1, true, &[0x61]), later).pli);
        assert!(r.pending.is_empty());
        assert_eq!(r.pending_bytes, 0);
    }
    #[test] fn reorder_payload_budget_bounds_large_packets() {
        let mut r = Receiver::default();
        let now = Instant::now();
        let payload = vec![0x61; MAX_RTP_PAYLOAD];
        r.push_at(p(0, 1, false, &[0x61]), now);
        let last = 1 + (MAX_REORDER_BYTES / MAX_RTP_PAYLOAD) as u16;
        for seq in 2..last {
            assert!(!r.push_at(p(seq, 1, false, &payload), now).pli);
        }
        assert_eq!(r.pending_bytes, MAX_REORDER_BYTES - MAX_RTP_PAYLOAD);
        assert!(r.push_at(p(last, 1, true, &payload), now).pli);
        assert!(r.pending.is_empty());
        assert_eq!(r.pending_bytes, 0);
    }
    #[test] fn large_reorder_window_bounds_frame_metadata() {
        let mut r = Receiver::default();
        let now = Instant::now();
        r.push_at(p(0, 0, true, &[0x61]), now);
        let last = 1 + MAX_REORDER_FRAME_RUNS as u16;
        for seq in 2..last {
            assert!(!r.push_at(p(seq, u32::from(seq), true, &[0x61]), now).pli);
        }
        assert!(r.push_at(p(last, u32::from(last), true, &[0x61]), now).pli);
        assert!(r.pending.is_empty());
    }
    #[test] fn reorder_deadline_applies_to_all_waiting_packets_and_on_ingress() {
        let now = Instant::now();
        let deadline = now + REORDER_WAIT;
        for late_packet in [false, true] {
            let mut r = Receiver::default();
            r.push_at(p(10, 1, false, &[0x7c, 0x85, 1]), now);
            r.push_at(p(12, 1, true, &[0x7c, 0x45, 3]), now);
            r.push_at(p(14, 2, true, &[0x65, 4]), now);
            assert_eq!(r.reorder_deadline(), Some(deadline));
            assert!(!r.expire_at(deadline - Duration::from_millis(1)).pli);
            let output = if late_packet {
                r.push_at(p(11, 1, false, &[0x7c, 5, 2]), deadline)
            } else {
                r.expire_at(deadline)
            };
            assert!(output.pli);
            assert_eq!(output.units, vec![vec![0, 0, 0, 1, 0x65, 4]]);
            assert_eq!(output.timestamps, vec![2]);
            assert_eq!(r.reorder_deadline(), None);
            assert_eq!(r.pending_bytes, 0);
        }
    }
    #[test] fn malformed_and_bounded() {
        for bytes in [vec![],vec![24,0,4,0x65],vec![0x7c,0xc5,1],vec![0xff]] {
            assert!(Receiver::default().push(p(1,1,true,&bytes)).pli);
        }
        let q=Latest::new(2);assert!(!q.push(1));q.push(2);assert!(q.push(3));assert_eq!(q.pop(),Some(2));assert_eq!(q.pop(),Some(3));
    }
}

#[cfg(test)] mod hevc_tests {
    use super::*;
    fn packet(seq:u16,ts:u32,marker:bool,payload:Vec<u8>)->Packet {Packet{seq,timestamp:ts,marker,payload,padding_only:false}}
    fn sample()->Vec<u8>{
        let mut au=vec![0,0,0,1,64,1,9,0,0,0,1,66,1,8,0,0,0,1,68,1,7,0,0,0,1,0x27,0x2b];
        au.extend((0..2501).map(|i|(i%251+1)as u8));au
    }
    fn payloads(mtu:usize,au:&[u8])->Vec<Vec<u8>>{
        let mut starts=Vec::new();let mut i=0;while i+4<au.len(){if au[i..].starts_with(&[0,0,0,1]){starts.push(i);i+=4}else{i+=1}}
        let mut out=Vec::new();for (n,&start) in starts.iter().enumerate(){let nal=&au[start+4..starts.get(n+1).copied().unwrap_or(au.len())];if nal.len()<=mtu{out.push(nal.to_vec());continue}let chunk=mtu-3;let count=(nal.len()-2+chunk-1)/chunk;for (j,part) in nal[2..].chunks(chunk).enumerate(){let mut p=vec![(nal[0]&0x81)|(49<<1),nal[1],((nal[0]>>1)&63)|if j==0{128}else{0}|if j+1==count{64}else{0}];p.extend_from_slice(part);out.push(p);}}out
    }
    #[test] fn host_payloader_round_trip_single_fu_and_reorder(){
        for mtu in [4,5,7,1190,9000] {
            let au=sample();let payloads=payloads(mtu,&au);let n=payloads.len();
            let mut packets:Vec<_>=payloads.into_iter().enumerate().map(|(i,b)|packet(65534u16.wrapping_add(i as u16),10,i+1==n,b.to_vec())).collect();
            // Start at the first sequence, then reorder adjacent packets across wraparound.
            for i in (1..n.saturating_sub(1)).step_by(2){packets.swap(i,i+1);}
            let mut r=Receiver::new(Codec::H265);let mut units=Vec::new();
            for p in packets {let o=r.push(p);assert!(!o.pli);units.extend(o.units);}
            assert_eq!(units,vec![au]);
        }
    }
    #[test] fn high_packet_rate_reorder_across_wrap_recovers_the_same_unit() {
        let mut au = sample();
        au.resize(84 * 1190, 0x55);
        let payloads = payloads(1190, &au);
        let count = payloads.len();
        let mut packets: Vec<_> = payloads.into_iter().enumerate().map(|(i, payload)| {
            packet(65_532u16.wrapping_add(i as u16), 1, i + 1 == count, payload)
        }).collect();
        // Delay sequence zero after the start FU while 64 successors arrive.
        let held_index = 4;
        let delayed_index = held_index + 64;
        packets[held_index..=delayed_index].rotate_left(1);
        let now = Instant::now();
        let delayed_arrival = now + Duration::from_millis(10);
        let mut receiver = Receiver::new(Codec::H265);
        let mut units = Vec::new();
        for (i, packet) in packets.into_iter().enumerate() {
            let arrival = if i < delayed_index { now } else { delayed_arrival };
            let output = receiver.push_at(packet, arrival);
            assert!(!output.pli);
            units.extend(output.units);
        }
        assert_eq!(units, vec![au]);
        assert_eq!(receiver.reorder_deadline(), None);
        assert_eq!(receiver.pending_bytes, 0);
    }
    #[test] fn aggregation_and_malformed_packets(){
        let ap=vec![96,1,0,3,64,1,9,0,3,38,1,7];
        let mut r=Receiver::new(Codec::H265);
        assert_eq!(r.push(packet(0,0,true,ap)).units,vec![vec![0,0,0,1,64,1,9,0,0,0,1,38,1,7]]);
        for payload in [vec![],vec![64],vec![128,1],vec![64,0],vec![96,1],vec![96,1,0,4,38,1,7],
            vec![96,1,0,2,96,1],vec![98,1,0xc1,3],vec![98,1,0x41,3],vec![98,1,0xb0,3],vec![100,1,7]] {
            let o=Receiver::new(Codec::H265).push(packet(1,1,true,payload));assert!(o.pli);assert!(o.units.is_empty());
        }
    }
    #[test] fn loss_duplicates_incomplete_tail_and_header_mismatch(){
        let payloads=payloads(1190,&sample());
        let mut r=Receiver::new(Codec::H265);
        // Parameter sets followed by a fragmented IDR; lose its middle fragment.
        for (i,p) in payloads.iter().enumerate().take(4){r.push(packet(i as u16,1,false,p.to_vec()));}
        let tail=packet(5,1,true,payloads[5].to_vec());
        assert!(r.push(tail.clone()).units.is_empty());assert!(r.push(tail).units.is_empty());
        let o=r.expire_at(Instant::now()+Duration::from_millis(50));assert!(o.pli);assert!(o.units.is_empty());
        assert_eq!(r.push(packet(6,2,true,vec![38,1,9])).units.len(),1);
        r.push(packet(7,3,false,vec![98,1,0x93,7]));
        assert!(r.expire_at(Instant::now()+Duration::from_millis(201)).pli);
        let mut r=Receiver::new(Codec::H265);r.push(packet(0,0,false,vec![98,1,0x93,7]));
        let o=r.push(packet(1,0,true,vec![98,2,0x53,8]));assert!(o.pli);assert!(o.units.is_empty());
    }
}
