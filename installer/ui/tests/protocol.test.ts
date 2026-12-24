import {beforeEach, afterEach, describe, expect, it, vi} from 'vitest';

const bridge=vi.hoisted(()=>({invoke:vi.fn(),listen:vi.fn()}));
vi.mock('@tauri-apps/api/core',()=>({invoke:bridge.invoke}));
vi.mock('@tauri-apps/api/event',()=>({listen:bridge.listen}));

beforeEach(()=>{
  vi.resetModules();vi.clearAllMocks();
  vi.stubGlobal('navigator',{userAgent:'Windows'});
  vi.stubGlobal('localStorage',{getItem:()=> 'en'});
});
afterEach(()=>vi.unstubAllGlobals());

describe('desktop host protocol',()=>{
  it('selects the backend and retains parameters',async()=>{
    const {request}=await import('../src/protocol');
    bridge.invoke.mockResolvedValue({accepted:true});
    expect(await request('plan',{serial:'fixture',choices:{method:'part'}})).toEqual({accepted:true});
    expect(bridge.invoke).toHaveBeenCalledWith('backend_request',{command:'plan',params:{serial:'fixture',choices:{method:'part'}}});
  });
  it('uses native file selection without converting cancellation into a path',async()=>{
    const {native}=await import('../src/protocol');
    bridge.invoke.mockResolvedValue(null);
    expect(await native('pick_package')).toBeNull();
  });
  it('unregisters event listeners',async()=>{
    const {subscribe}=await import('../src/protocol');const stop=vi.fn();
    bridge.listen.mockResolvedValue(stop);
    const handler=vi.fn();const dispose=await subscribe(handler);dispose();expect(stop).toHaveBeenCalledOnce();
  });
});

it.each(['device disconnected',{message:'USB permission denied'},{error:'not enough storage'}])('formats native errors without [object Object]: %j',async value=>{
  const {bridgeError}=await import('../src/protocol');const error=bridgeError(value);
  expect(error).toBeInstanceOf(Error);expect(error.message).not.toContain('[object Object]');
  expect(error.message).not.toBe('');
});
