const {test}=require('node:test');
const assert=require('node:assert/strict');
test('picker follows decoder and host capabilities independently of display refresh',async()=>{
  const {FPS_TIERS,selectableFps}=await import('../entry/src/main/ets/pages/FrameRate.ts');
  assert.deepEqual(FPS_TIERS,[30,60,90,144]);
  for(const [decoder,remote,expected] of [[165,null,144],[240,90,90],[60,144,60],[120,144,90],[240,null,144],[0,144,30],[24,144,0]]) {
    assert.equal(selectableFps(decoder,remote),expected);
  }
});
