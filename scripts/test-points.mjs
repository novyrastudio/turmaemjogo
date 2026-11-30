import assert from 'node:assert/strict';
import { canRedeem, nextBalance } from '../src/lib/points.ts';

assert.equal(nextBalance(10, 5), 15, 'credit should increase balance');
assert.equal(nextBalance(10, -3), 7, 'discount should reduce balance');
assert.throws(() => nextBalance(2, -3), /Saldo insuficiente/, 'balance must not go below zero');
assert.throws(() => nextBalance(4, 0), /inteiro diferente de zero/, 'zero value must be rejected');
assert.equal(canRedeem(20, 15, 1), true, 'sufficient balance and stock can redeem');
assert.equal(canRedeem(10, 15, 1), false, 'insufficient balance cannot redeem');
assert.equal(canRedeem(20, 15, 0), false, 'empty stock cannot redeem');
assert.equal(canRedeem(20, 0, 1), false, 'zero price cannot redeem');
console.log('8 point and redemption assertions passed.');
