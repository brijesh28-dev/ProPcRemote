using System;

namespace ProPcRemote.Backend
{
    public sealed record RemotePolicySnapshot(
        bool SafeModeEnabled = false,
        bool AllowInput = true,
        bool AllowFileAccess = true,
        bool AllowPowerControls = true,
        bool RestrictFilesToUserProfile = false,
        string? CustomReceiveInbox = null,
        string? ActiveTargetDisplay = null)
    {
        public static RemotePolicySnapshot Default { get; } = new();
    }

    public interface IRemotePolicyStore
    {
        RemotePolicySnapshot Current { get; }
        void Update(Func<RemotePolicySnapshot, RemotePolicySnapshot> mutator);
        void Set(RemotePolicySnapshot snapshot);
    }

    public sealed class InMemoryRemotePolicyStore : IRemotePolicyStore
    {
        private RemotePolicySnapshot _current;
        private readonly object _lock = new();

        public InMemoryRemotePolicyStore(RemotePolicySnapshot? initial = null)
        {
            _current = initial ?? RemotePolicySnapshot.Default;
        }

        public RemotePolicySnapshot Current
        {
            get
            {
                lock (_lock)
                    return _current;
            }
        }

        public void Update(Func<RemotePolicySnapshot, RemotePolicySnapshot> mutator)
        {
            lock (_lock)
                _current = mutator(_current);
        }

        public void Set(RemotePolicySnapshot snapshot)
        {
            lock (_lock)
                _current = snapshot;
        }
    }
}
