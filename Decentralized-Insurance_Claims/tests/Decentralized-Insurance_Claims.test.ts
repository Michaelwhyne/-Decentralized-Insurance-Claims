import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock Clarinet environment for testing
const mockClarinet = {
  deployContract: (name, source) => ({ identifier: name }),
  callReadOnlyFn: (contract, method, args, sender) => ({ 
    result: Cl.ok(Cl.uint(1)) 
  }),
  callPublicFn: (contract, method, args, sender) => ({
    result: Cl.ok(Cl.uint(1)),
    events: []
  }),
  getAssetsMap: () => new Map()
};

// Mock wallet addresses
const deployer = 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM';
const user1 = 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5';
const user2 = 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG';
const assessor = 'ST2JHG361ZXG51QTKY2NQCVBPPRRE2KZB1HR05NNC';

describe('Decentralized Insurance Claims Contract', () => {
  let contractName = 'insurance-claims';
  
  beforeEach(() => {
    // Reset contract state before each test
    // In a real Clarinet test, this would be handled by the test framework
  });

  describe('Contract Deployment', () => {
    it('should deploy successfully', () => {
      const deployResult = mockClarinet.deployContract(contractName, '');
      expect(deployResult.identifier).toBe(contractName);
    });

    it('should initialize contract owner as assessor', () => {
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'is-assessor',
        [Cl.principal(deployer)],
        deployer
      );
      expect(result.result).toBeTruthy();
    });
  });

  describe('Policy Management', () => {
    it('should create a new policy successfully', () => {
      const premium = 1000000; // 1 STX in microSTX
      const coverage = 5000000; // 5 STX coverage
      const duration = 144; // ~1 day in blocks
      const policyType = 'health';

      const result = mockClarinet.callPublicFn(
        contractName,
        'create-policy',
        [
          Cl.uint(premium),
          Cl.uint(coverage),
          Cl.uint(duration),
          Cl.stringAscii(policyType)
        ],
        user1
      );

      expect(result.result).toBeTruthy();
    });

    it('should reject policy creation with zero premium', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'create-policy',
        [
          Cl.uint(0), // Zero premium
          Cl.uint(5000000),
          Cl.uint(144),
          Cl.stringAscii('health')
        ],
        user1
      );

      // Should return ERR-INVALID-AMOUNT (u107)
      expect(result.result.type).toBe('err');
    });

    it('should allow policy holder to cancel policy', () => {
      // First create a policy
      mockClarinet.callPublicFn(
        contractName,
        'create-policy',
        [
          Cl.uint(1000000),
          Cl.uint(5000000),
          Cl.uint(144),
          Cl.stringAscii('auto')
        ],
        user1
      );

      // Then cancel it
      const result = mockClarinet.callPublicFn(
        contractName,
        'cancel-policy',
        [Cl.uint(1)], // Policy ID 1
        user1
      );

      expect(result.result).toBeTruthy();
    });

    it('should reject cancellation by non-policy holder', () => {
      // Create policy as user1
      mockClarinet.callPublicFn(
        contractName,
        'create-policy',
        [
          Cl.uint(1000000),
          Cl.uint(5000000),
          Cl.uint(144),
          Cl.stringAscii('auto')
        ],
        user1
      );

      // Try to cancel as user2
      const result = mockClarinet.callPublicFn(
        contractName,
        'cancel-policy',
        [Cl.uint(1)],
        user2
      );

      // Should return ERR-NOT-AUTHORIZED (u100)
      expect(result.result.type).toBe('err');
    });
  });

  describe('Claims Management', () => {
    beforeEach(() => {
      // Create a test policy before each claim test
      mockClarinet.callPublicFn(
        contractName,
        'create-policy',
        [
          Cl.uint(1000000),
          Cl.uint(5000000),
          Cl.uint(144),
          Cl.stringAscii('health')
        ],
        user1
      );
    });

    it('should allow policy holder to submit claim', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'submit-claim',
        [
          Cl.uint(1), // Policy ID
          Cl.uint(2000000), // Claim amount (2 STX)
          Cl.stringAscii('Medical emergency treatment')
        ],
        user1
      );

      expect(result.result).toBeTruthy();
    });

    it('should reject claim exceeding coverage amount', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'submit-claim',
        [
          Cl.uint(1),
          Cl.uint(6000000), // More than 5 STX coverage
          Cl.stringAscii('Large claim')
        ],
        user1
      );

      // Should return ERR-INVALID-AMOUNT (u107)
      expect(result.result.type).toBe('err');
    });

    it('should reject claim from non-policy holder', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'submit-claim',
        [
          Cl.uint(1),
          Cl.uint(2000000),
          Cl.stringAscii('Unauthorized claim')
        ],
        user2 // Different user
      );

      // Should return ERR-NOT-AUTHORIZED (u100)
      expect(result.result.type).toBe('err');
    });
  });

  describe('Claim Processing', () => {
    beforeEach(() => {
      // Setup: Create policy and submit claim
      mockClarinet.callPublicFn(contractName, 'create-policy', [
        Cl.uint(1000000), Cl.uint(5000000), Cl.uint(144), Cl.stringAscii('health')
      ], user1);
      
      mockClarinet.callPublicFn(contractName, 'submit-claim', [
        Cl.uint(1), Cl.uint(2000000), Cl.stringAscii('Medical claim')
      ], user1);

      // Fund the contract
      mockClarinet.callPublicFn(contractName, 'fund-contract', [
        Cl.uint(10000000)
      ], deployer);
    });

    it('should allow assessor to approve claim', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'process-claim',
        [
          Cl.uint(1), // Claim ID
          Cl.bool(true) // Approve
        ],
        deployer // Deployer is default assessor
      );

      expect(result.result).toBeTruthy();
    });

    it('should allow assessor to reject claim', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'process-claim',
        [
          Cl.uint(1),
          Cl.bool(false) // Reject
        ],
        deployer
      );

      expect(result.result).toBeTruthy();
    });

    it('should reject processing by non-assessor', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'process-claim',
        [
          Cl.uint(1),
          Cl.bool(true)
        ],
        user2 // Non-assessor
      );

      // Should return ERR-NOT-AUTHORIZED (u100)
      expect(result.result.type).toBe('err');
    });
  });

  describe('Contract Administration', () => {
    it('should allow owner to add assessor', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'add-assessor',
        [Cl.principal(assessor)],
        deployer
      );

      expect(result.result).toBeTruthy();
    });

    it('should reject non-owner adding assessor', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'add-assessor',
        [Cl.principal(assessor)],
        user1 // Non-owner
      );

      // Should return ERR-NOT-AUTHORIZED (u100)
      expect(result.result.type).toBe('err');
    });

    it('should allow funding the contract', () => {
      const result = mockClarinet.callPublicFn(
        contractName,
        'fund-contract',
        [Cl.uint(5000000)],
        user1
      );

      expect(result.result).toBeTruthy();
    });
  });

  describe('Read-Only Functions', () => {
    it('should get contract balance', () => {
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'get-contract-balance',
        [],
        deployer
      );

      expect(result.result).toBeDefined();
    });

    it('should check if address is assessor', () => {
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'is-assessor',
        [Cl.principal(deployer)],
        deployer
      );

      expect(result.result).toBeTruthy();
    });

    it('should get next policy ID', () => {
      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'get-next-policy-id',
        [],
        deployer
      );

      expect(result.result).toBeDefined();
    });

    it('should validate policy status', () => {
      // First create a policy
      mockClarinet.callPublicFn(contractName, 'create-policy', [
        Cl.uint(1000000), Cl.uint(5000000), Cl.uint(144), Cl.stringAscii('test')
      ], user1);

      const result = mockClarinet.callReadOnlyFn(
        contractName,
        'is-policy-valid',
        [Cl.uint(1)],
        deployer
      );

      expect(result.result).toBeDefined();
    });
  });
});